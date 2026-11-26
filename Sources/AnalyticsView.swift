import SwiftUI

enum AnalyticsRangePreset: String, CaseIterable, Identifiable {
    case all = "All"
    case today = "Today"
    case weekly = "Weekly"
    case last7 = "7D"
    case last15 = "15D"
    case last30 = "30D"

    var id: String { rawValue }
}

enum AnalyticsSortMetric: String, CaseIterable, Identifiable {
    case gross = "Gross"
    case sold = "Tickets"
    case occupancy = "Occ %"

    var id: String { rawValue }
}

struct AnalyticsView: View {
    let onSelectShow: (ShowRecord) -> Void

    @ObservedObject private var storage = QFXStorage.shared
    @State private var rangePreset: AnalyticsRangePreset = .all
    @State private var selectedCity: String = "ALL"
    @State private var selectedMovie: String = "ALL"
    @State private var sortMetric: AnalyticsSortMetric = .gross
    @State private var searchQuery: String = ""
    @State private var selectedTab: Int = 0

    // Calendar tab state
    @State private var calYear: Int = Calendar.current.component(.year, from: Date())
    @State private var calMonth: Int = Calendar.current.component(.month, from: Date())
    @State private var pickedCalDate: String? = nil

    // Custom City Watchlist (persisted via AppStorage)
    @AppStorage("qfx_watched_city") private var watchedCity: String = "Narayanghat"
    @State private var cityWatchInput: String = ""

    var body: some View {
        VStack(spacing: 8) {
            let shows = filteredShows()
            let totalGross = shows.reduce(0.0) { $0 + $1.gross_npr }
            let totalNet = shows.reduce(0.0) { $0 + $1.net_npr }
            let totalSold = shows.reduce(0) { $0 + $1.sold }
            let totalCap = shows.reduce(0) { $0 + $1.capacity }
            let totalBO = shows.reduce(0) { $0 + $1.boxoffice_sold }
            let totalONL = shows.reduce(0) { $0 + $1.online_sold }
            let occ = totalCap > 0 ? Double(totalSold) / Double(totalCap) * 100.0 : 0.0
            let distinctDays = Set(shows.map(\.date)).count
            let avgDailyGross = distinctDays > 0 ? totalGross / Double(distinctDays) : 0.0

            // Top KPI Banner
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("NPR \(QFXHelpers.fmtNp(totalGross))")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundColor(Color(hex: "#34D399"))
                    Spacer()
                    Text("Net: \(QFXHelpers.fmtNp(totalNet))")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Color(hex: "#9CA3AF"))
                }

                Text("\(QFXHelpers.fmtNp(totalSold))/\(QFXHelpers.fmtNp(totalCap)) tix (\(String(format: "%.1f", occ))%) • \(shows.count) shows across \(distinctDays) day(s)")
                    .font(.system(size: 11))
                    .foregroundColor(Color(hex: "#D1D5DB"))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)

                Text("Avg/Day: NPR \(QFXHelpers.fmtNp(avgDailyGross)) • BO: \(QFXHelpers.fmtNp(totalBO)) vs ONL: \(QFXHelpers.fmtNp(totalONL))")
                    .font(.system(size: 11))
                    .foregroundColor(Color(hex: "#60A5FA"))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .padding(12)
            .background(Color(hex: "#131926"))
            .cornerRadius(12)

            // Range Preset Strip: All, Today, Weekly, 7D, 15D, 30D
            HStack(spacing: 5) {
                ForEach(AnalyticsRangePreset.allCases) { preset in
                    Button {
                        rangePreset = preset
                        pickedCalDate = nil
                    } label: {
                        Text(preset.rawValue)
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 30)
                            .background(rangePreset == preset ? Color(hex: "#7C3AED") : Color(hex: "#1F2937"))
                            .cornerRadius(7)
                    }
                }
            }

            // Secondary Filter Row: City, Movie, Sort Metric
            HStack(spacing: 6) {
                Menu {
                    Button("All Cities") { selectedCity = "ALL" }
                    ForEach(allCities(), id: \.self) { c in
                        Button(c) { selectedCity = c }
                    }
                } label: {
                    FilterChipLabel(
                        title: selectedCity == "ALL" ? "City: ALL" : String(selectedCity.prefix(10)),
                        active: selectedCity != "ALL"
                    )
                }

                Menu {
                    Button("All Movies") { selectedMovie = "ALL" }
                    ForEach(allMovies(), id: \.self) { m in
                        Button(m) { selectedMovie = m }
                    }
                } label: {
                    FilterChipLabel(
                        title: selectedMovie == "ALL" ? "Movie: ALL" : String(selectedMovie.prefix(10)),
                        active: selectedMovie != "ALL"
                    )
                }

                Menu {
                    ForEach(AnalyticsSortMetric.allCases) { metric in
                        Button("Sort: \(metric.rawValue)") { sortMetric = metric }
                    }
                } label: {
                    FilterChipLabel(title: "Sort: \(sortMetric.rawValue)", active: true, customColor: Color(hex: "#1E3A8A"))
                }
            }

            // Search Bar
            TextField("Search movie, cinema, hall, city, or channel...", text: $searchQuery)
                .font(.system(size: 13))
                .padding(8)
                .background(Color(hex: "#161B26"))
                .cornerRadius(8)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)

            // 5 Analytics Tabs
            Picker("Analytics Tab", selection: $selectedTab) {
                Text("Movies").tag(0)
                Text("Calendar").tag(1)
                Text("BO vs ONL").tag(2)
                Text("Cinemas").tag(3)
                Text("Cities").tag(4)
            }
            .pickerStyle(.segmented)

            // Tab Content
            if selectedTab == 0 {
                moviesTab(shows: shows, totalGross: totalGross)
            } else if selectedTab == 1 {
                calendarTab(shows: shows)
            } else if selectedTab == 2 {
                channelSplitTab(shows: shows)
            } else if selectedTab == 3 {
                cinemasTab(shows: shows, totalGross: totalGross)
            } else {
                citiesTab(shows: shows, totalGross: totalGross)
            }
        }
        .padding(.horizontal, 12)
        .background(Color(hex: "#0B0F17").ignoresSafeArea())
        .navigationTitle("QFX Analytics")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("Reset") {
                    rangePreset = .all
                    selectedCity = "ALL"
                    selectedMovie = "ALL"
                    searchQuery = ""
                    pickedCalDate = nil
                }
                Button("Reload") {
                    Task { await storage.refreshCache(force: true) }
                }
            }
        }
        .task {
            await storage.refreshCache()
            cityWatchInput = watchedCity
            if let latest = storage.availableDates.sorted(by: >).first {
                let parts = latest.split(separator: "-")
                if parts.count == 3, let y = Int(parts[0]), let m = Int(parts[1]) {
                    calYear = y
                    calMonth = m
                }
            }
        }
    }

    // MARK: - Tab 1: Movies Performance
    @ViewBuilder
    private func moviesTab(shows: [ShowRecord], totalGross: Double) -> some View {
        let ranked = groupAndSort(shows: shows, keyPath: \.movie)
        List {
            ForEach(Array(ranked.enumerated()), id: \.element.key) { idx, item in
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
                                .frame(width: max(4, geo.size.width * CGFloat(min(1.0, share / 100.0))))
                        }
                    }
                    .frame(height: 6)

                    Text("NPR \(QFXHelpers.fmtNp(item.gross)) • \(QFXHelpers.fmtNp(item.sold))/\(QFXHelpers.fmtNp(item.cap)) (\(String(format: "%.1f", item.occ))%) • \(item.shows) shows")
                        .font(.system(size: 11))
                        .foregroundColor(Color(hex: "#9CA3AF"))

                    if item.bo > 0 || item.onl > 0 {
                        let totCh = item.bo + item.onl
                        let onlPct = totCh > 0 ? Int((Double(item.onl) / Double(totCh) * 100).rounded()) : 0
                        Text("BO: \(QFXHelpers.fmtNp(item.bo))  |  Online: \(QFXHelpers.fmtNp(item.onl)) (\(onlPct)%)")
                            .font(.system(size: 11))
                            .foregroundColor(Color(hex: "#60A5FA"))
                    }
                }
                .padding(.vertical, 4)
                .listRowBackground(Color(hex: "#161B26"))
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    // MARK: - Tab 2: Monthly Calendar Heatmap
    @ViewBuilder
    private func calendarTab(shows: [ShowRecord]) -> some View {
        let dailyMap = Dictionary(grouping: shows, by: \.date).mapValues { dayShows -> (gross: Double, sold: Int, cap: Int, count: Int) in
            let g = dayShows.reduce(0.0) { $0 + $1.gross_npr }
            let s = dayShows.reduce(0) { $0 + $1.sold }
            let c = dayShows.reduce(0) { $0 + $1.capacity }
            return (g, s, c, dayShows.count)
        }
        let maxDayGross = dailyMap.values.map(\.gross).max() ?? 1.0

        ScrollView {
            VStack(spacing: 10) {
                HStack {
                    Button("◀") { shiftCalMonth(-1) }
                        .frame(width: 36, height: 30)
                        .background(Color(hex: "#1F2937"))
                        .cornerRadius(8)
                    Spacer()
                    Text("\(Calendar.current.monthSymbols[calMonth - 1]) \(String(calYear))")
                        .font(.system(size: 15, weight: .bold))
                    Spacer()
                    Button("▶") { shiftCalMonth(1) }
                        .frame(width: 36, height: 30)
                        .background(Color(hex: "#1F2937"))
                        .cornerRadius(8)
                }

                let weekdays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 4) {
                    ForEach(weekdays, id: \.self) { wd in
                        Text(wd)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(Color(hex: "#9CA3AF"))
                    }

                    ForEach(Array(calDays().enumerated()), id: \.offset) { _, day in
                        if day == 0 {
                            Color.clear.frame(height: 50)
                        } else {
                            let dStr = String(format: "%04d-%02d-%02d", calYear, calMonth, day)
                            let stat = dailyMap[dStr]
                            let intensity = stat != nil ? min(1.0, max(0.25, stat!.gross / maxDayGross)) : 0.0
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
                    let occ = st.cap > 0 ? Double(st.sold) / Double(st.cap) * 100.0 : 0.0
                    VStack(alignment: .leading, spacing: 4) {
                        Text("📅 \(d) Summary")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(Color(hex: "#93C5FD"))
                        Text("Gross: NPR \(QFXHelpers.fmtNp(st.gross)) • Tickets: \(QFXHelpers.fmtNp(st.sold))/\(QFXHelpers.fmtNp(st.cap)) (\(String(format: "%.1f", occ))%) • \(st.count) shows")
                            .font(.system(size: 12))
                            .foregroundColor(.white)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(Color(hex: "#131926"))
                    .cornerRadius(10)
                }
            }
            .padding(.bottom, 12)
        }
    }

    // MARK: - Tab 3: BO vs Online Channel Breakdown
    @ViewBuilder
    private func channelSplitTab(shows: [ShowRecord]) -> some View {
        let totalBO = shows.reduce(0) { $0 + $1.boxoffice_sold }
        let totalONL = shows.reduce(0) { $0 + $1.online_sold }
        let totalBoth = totalBO + totalONL
        let boPct = totalBoth > 0 ? Double(totalBO) / Double(totalBoth) * 100.0 : 0.0
        let onlPct = totalBoth > 0 ? Double(totalONL) / Double(totalBoth) * 100.0 : 0.0

        var channelTotals: [String: Int] = [:]
        for s in shows {
            let map = s.channel_counts.isEmpty ? QFXHelpers.parseChannelBreakdownString(s.channel_breakdown) : s.channel_counts
            for (k, v) in map { channelTotals[k, default: 0] += v }
        }
        let sortedChannels = channelTotals.sorted { $0.value > $1.value }

        List {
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
                                .frame(width: max(0, geo.size.width * CGFloat(boPct / 100.0)))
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
                ForEach(sortedChannels, id: \.key) { ch, count in
                    let pct = totalBoth > 0 ? Double(count) / Double(totalBoth) * 100.0 : 0.0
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
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    // MARK: - Tab 4: Cinemas Leaderboard
    @ViewBuilder
    private func cinemasTab(shows: [ShowRecord], totalGross: Double) -> some View {
        let grouped = Dictionary(grouping: shows) { "\($0.cinema) (\($0.city))" }
        let ranked = grouped.map { key, list -> StatEntry in
            let g = list.reduce(0.0) { $0 + $1.gross_npr }
            let s = list.reduce(0) { $0 + $1.sold }
            let c = list.reduce(0) { $0 + $1.capacity }
            let bo = list.reduce(0) { $0 + $1.boxoffice_sold }
            let onl = list.reduce(0) { $0 + $1.online_sold }
            let occ = c > 0 ? Double(s) / Double(c) * 100.0 : 0.0
            return StatEntry(key: key, gross: g, sold: s, cap: c, bo: bo, onl: onl, shows: list.count, occ: occ)
        }.sorted(by: sortComparator)

        List {
            ForEach(Array(ranked.enumerated()), id: \.element.key) { idx, item in
                VStack(alignment: .leading, spacing: 4) {
                    Text("#\(idx + 1) \(item.key)")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(.white)
                    Text("NPR \(QFXHelpers.fmtNp(item.gross)) • \(QFXHelpers.fmtNp(item.sold))/\(QFXHelpers.fmtNp(item.cap)) (\(String(format: "%.1f", item.occ))%) • \(item.shows) shows")
                        .font(.system(size: 11))
                        .foregroundColor(Color(hex: "#9CA3AF"))
                }
                .padding(.vertical, 3)
                .listRowBackground(Color(hex: "#161B26"))
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    // MARK: - Tab 5: Cities & Custom City Watchlist
    @ViewBuilder
    private func citiesTab(shows: [ShowRecord], totalGross: Double) -> some View {
        let ranked = groupAndSort(shows: shows, keyPath: \.city)
        let watchTarget = watchedCity.trimmingCharacters(in: .whitespacesAndNewlines)
        let watchedShows = shows.filter { !watchTarget.isEmpty && $0.city.localizedCaseInsensitiveContains(watchTarget) }
        let watchedByCinema = Dictionary(grouping: watchedShows, by: \.cinema).map { cinema, list -> StatEntry in
            let g = list.reduce(0.0) { $0 + $1.gross_npr }
            let s = list.reduce(0) { $0 + $1.sold }
            let c = list.reduce(0) { $0 + $1.capacity }
            let bo = list.reduce(0) { $0 + $1.boxoffice_sold }
            let onl = list.reduce(0) { $0 + $1.online_sold }
            let occ = c > 0 ? Double(s) / Double(c) * 100.0 : 0.0
            return StatEntry(key: cinema, gross: g, sold: s, cap: c, bo: bo, onl: onl, shows: list.count, occ: occ)
        }.sorted(by: sortComparator)

        List {
            Section(header: Text("City Watchlist (All Cinemas in Target City)").foregroundColor(Color(hex: "#A78BFA"))) {
                HStack(spacing: 8) {
                    TextField("Enter city (e.g. Narayanghat)", text: $cityWatchInput)
                        .font(.system(size: 13))
                        .padding(7)
                        .background(Color(hex: "#1F2937"))
                        .cornerRadius(7)
                    Button("Track") {
                        watchedCity = cityWatchInput.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                    .font(.system(size: 12, weight: .bold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(Color(hex: "#7C3AED"))
                    .foregroundColor(.white)
                    .cornerRadius(7)
                }
                .listRowBackground(Color(hex: "#131926"))

                if watchedByCinema.isEmpty {
                    Text("No cached shows found for '\(watchTarget)'.")
                        .font(.system(size: 12))
                        .foregroundColor(Color(hex: "#9CA3AF"))
                        .listRowBackground(Color(hex: "#161B26"))
                } else {
                    ForEach(watchedByCinema, id: \.key) { item in
                        VStack(alignment: .leading, spacing: 3) {
                            Text("📍 \(item.key)")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundColor(Color(hex: "#34D399"))
                            Text("NPR \(QFXHelpers.fmtNp(item.gross)) • \(QFXHelpers.fmtNp(item.sold))/\(QFXHelpers.fmtNp(item.cap)) (\(String(format: "%.1f", item.occ))%) • \(item.shows) shows")
                                .font(.system(size: 11))
                                .foregroundColor(Color(hex: "#D1D5DB"))
                        }
                        .listRowBackground(Color(hex: "#161B26"))
                    }
                }
            }

            Section(header: Text("All Cities Ranking").foregroundColor(Color(hex: "#93C5FD"))) {
                ForEach(Array(ranked.enumerated()), id: \.element.key) { idx, item in
                    VStack(alignment: .leading, spacing: 3) {
                        Text("#\(idx + 1) \(item.key)")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(.white)
                        Text("NPR \(QFXHelpers.fmtNp(item.gross)) • \(QFXHelpers.fmtNp(item.sold))/\(QFXHelpers.fmtNp(item.cap)) (\(String(format: "%.1f", item.occ))%) • \(item.shows) shows")
                            .font(.system(size: 11))
                            .foregroundColor(Color(hex: "#9CA3AF"))
                    }
                    .listRowBackground(Color(hex: "#161B26"))
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    // MARK: - Helpers & Filtering
    private struct StatEntry {
        let key: String
        let gross: Double
        let sold: Int
        let cap: Int
        let bo: Int
        let onl: Int
        let shows: Int
        let occ: Double
    }

    private func sortComparator(_ a: StatEntry, _ b: StatEntry) -> Bool {
        switch sortMetric {
        case .gross: return a.gross > b.gross
        case .sold: return a.sold > b.sold
        case .occupancy: return a.occ > b.occ
        }
    }

    private func groupAndSort(shows: [ShowRecord], keyPath: KeyPath<ShowRecord, String>) -> [StatEntry] {
        let grouped = Dictionary(grouping: shows, by: { $0[keyPath: keyPath] })
        return grouped.map { key, list in
            let g = list.reduce(0.0) { $0 + $1.gross_npr }
            let s = list.reduce(0) { $0 + $1.sold }
            let c = list.reduce(0) { $0 + $1.capacity }
            let bo = list.reduce(0) { $0 + $1.boxoffice_sold }
            let onl = list.reduce(0) { $0 + $1.online_sold }
            let occ = c > 0 ? Double(s) / Double(c) * 100.0 : 0.0
            return StatEntry(key: key, gross: g, sold: s, cap: c, bo: bo, onl: onl, shows: list.count, occ: occ)
        }.sorted(by: sortComparator)
    }

    private func allCities() -> [String] { Array(Set(storage.cachedShowsList.map(\.city))).sorted() }
    private func allMovies() -> [String] { Array(Set(storage.cachedShowsList.map(\.movie))).sorted() }

    private func allowedDateSet() -> Set<String>? {
        let sortedDates = Array(storage.availableDates).sorted(by: >)
        switch rangePreset {
        case .all:
            return nil
        case .today:
            let today = QFXHelpers.todayString()
            return storage.availableDates.contains(today) ? [today] : (sortedDates.first.map { [$0] } ?? [])
        case .weekly, .last7:
            return Set(sortedDates.prefix(7))
        case .last15:
            return Set(sortedDates.prefix(15))
        case .last30:
            return Set(sortedDates.prefix(30))
        }
    }

    private func filteredShows() -> [ShowRecord] {
        let allowedDates = allowedDateSet()
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        return storage.cachedShowsList.filter { s in
            if let allowed = allowedDates, !allowed.contains(s.date) { return false }
            if selectedCity != "ALL" && s.city != selectedCity { return false }
            if selectedMovie != "ALL" && s.movie != selectedMovie { return false }
            if !q.isEmpty {
                let hay = "\(s.ss_id) \(s.date) \(s.city) \(s.cinema) \(s.hall) \(s.movie) \(s.channel_breakdown)".lowercased()
                if !hay.contains(q) { return false }
            }
            return true
        }
    }

    private func shiftCalMonth(_ delta: Int) {
        calMonth += delta
        if calMonth < 1 { calMonth = 12; calYear -= 1 }
        if calMonth > 12 { calMonth = 1; calYear += 1 }
    }

    private func calDays() -> [Int] {
        var comps = DateComponents()
        comps.year = calYear
        comps.month = calMonth
        comps.day = 1
        let cal = Calendar.current
        guard let firstDate = cal.date(from: comps),
              let range = cal.range(of: .day, in: .month, for: firstDate) else { return [] }
        let weekday = cal.component(.weekday, from: firstDate)
        return Array(repeating: 0, count: weekday - 1) + Array(range)
    }
}