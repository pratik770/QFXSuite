import SwiftUI

struct AnalyticsView: View {
    let onSelectShow: (ShowRecord) -> Void

    @ObservedObject private var storage = QFXStorage.shared
    @State private var rangePreset: AnalyticsRangePreset = .all
    @State private var selectedDate: String = "ALL"
    @State private var selectedEndDate: String? = nil
    @State private var selectedCity: String = "ALL"
    @State private var selectedCinema: String = "ALL"
    @State private var selectedMovie: String = "ALL"
    @State private var selectedSlot: AnalyticsSlotFilter = .all
    @State private var selectedDayNum: Int = 0
    @State private var sortMetric: AnalyticsSortMetric = .gross
    @State private var selectedTab: Int = 0
    @State private var pickedCalDate: String? = nil

    @AppStorage("qfx_watchlist_cities") private var watchlistRaw: String = "Narayangarh"

    @State private var showCopyPicker = false
    @State private var showDateCalendar = false
    @State private var showMoviePicker = false
    @State private var shareItems: [Any] = []
    @State private var showShareSheet = false
    @State private var copiedBanner = false
    @State private var isImporting = false
    @State private var importAlertMsg: String?

    private var watchlist: [String] {
        watchlistRaw
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private var dateChipLabel: String {
        if selectedDate == "ALL" {
            return "Date: ALL"
        }
        if let end = selectedEndDate, end.count == 10, end != selectedDate {
            let bounds = [selectedDate, end].sorted()
            return "\(bounds[0].suffix(5))→\(bounds[1].suffix(5))"
        }
        return "Date: \(selectedDate.suffix(5))"
    }

    private var activeRangeTitle: String {
        if selectedDate == "ALL" {
            return rangePreset.rawValue
        }
        if let end = selectedEndDate, end.count == 10, end != selectedDate {
            let bounds = [selectedDate, end].sorted()
            return "\(bounds[0]) → \(bounds[1])"
        }
        return selectedDate
    }

    var body: some View {
        ZStack {
            VStack(spacing: 7) {
                let shows = filteredShows(applyDateRange: true)
                let dateFilteredOnly = dateOnlyShows()
                let totalGross = shows.reduce(0.0) { $0 + $1.gross_npr }
                let totalNet = shows.reduce(0.0) { $0 + $1.net_npr }
                let totalSold = shows.reduce(0) { $0 + $1.sold }
                let totalCap = shows.reduce(0) { $0 + $1.capacity }
                let totalBO = shows.reduce(0) { $0 + $1.boxoffice_sold }
                let totalONL = shows.reduce(0) { $0 + $1.online_sold }
                let totalCh = totalBO + totalONL
                let boPct = totalCh > 0 ? (Double(totalBO) / Double(totalCh)) * 100.0 : 0.0
                let onlPct = totalCh > 0 ? (Double(totalONL) / Double(totalCh)) * 100.0 : 0.0
                let occ = totalCap > 0 ? (Double(totalSold) / Double(totalCap)) * 100.0 : 0.0
                let atp = totalSold > 0 ? Int((totalGross / Double(totalSold)).rounded()) : 0
                let sortedDates = Array(Set(shows.map(\.date))).sorted()
                let spanText = sortedDates.isEmpty
                    ? "No dates"
                    : "[\(sortedDates.first!) → \(sortedDates.last!)]"

                // 1. Top Action Buttons Bar
                HStack(spacing: 5) {
                    AnalyticsTopBtn(title: "Folder", bg: "#2563EB") {
                        showCopyPicker = true
                    }
                    AnalyticsTopBtn(title: "Reload", bg: "#1F2937") {
                        Task { await storage.refreshCache(force: true) }
                    }
                    AnalyticsTopBtn(title: "Reset", bg: "#1F2937") {
                        resetAllFilters()
                    }
                    AnalyticsTopBtn(title: copiedBanner ? "Copied!" : "Copy", bg: "#1F2937") {
                        copyAnalyticsReport(shows: shows)
                    }
                    AnalyticsTopBtn(title: "Card 4:5", bg: "#7C3AED") {
                        exportCard4x5(shows: shows, spanText: spanText)
                    }
                    AnalyticsTopBtn(title: "CSV", bg: "#059669") {
                        exportCSV(shows: shows)
                    }
                }

                // 2. Cumulative Gross KPI Card
                VStack(alignment: .leading, spacing: 3) {
                    Text("Cumulative Gross: NPR \(QFXHelpers.fmtNp(totalGross)) (Net: \(QFXHelpers.fmtNp(totalNet)))")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(Color(hex: "#34D399"))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)

                    Text("\(sortedDates.count) day(s) \(spanText) • \(QFXHelpers.fmtNp(shows.count)) shows • \(QFXHelpers.fmtNp(totalSold))/\(QFXHelpers.fmtNp(totalCap)) tix (\(String(format: "%.1f", occ))%) • ATP \(atp)")
                        .font(.system(size: 10.5))
                        .foregroundColor(Color(hex: "#D1D5DB"))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)

                    Text("BO: \(QFXHelpers.fmtNp(totalBO)) (\(String(format: "%.1f", boPct))%) vs Online: \(QFXHelpers.fmtNp(totalONL)) (\(String(format: "%.1f", onlPct))%) • Folder: QFX")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(Color(hex: "#60A5FA"))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(Color(hex: "#131926"))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(hex: "#1E3A8A"), lineWidth: 1))
                .cornerRadius(10)

                // 3. City Watchlist Card (Independent of all filters except Date / Timeframe)
                cityWatchlistBanner(dateShows: dateFilteredOnly)

                // 4. Two-Row Filter Chips
                VStack(spacing: 5) {
                    HStack(spacing: 5) {
                        Button {
                            showDateCalendar = true
                        } label: {
                            AnalyticsFilterChip(
                                title: dateChipLabel,
                                active: selectedDate != "ALL"
                            )
                        }

                        Menu {
                            Button("City: ALL") {
                                selectedCity = "ALL"
                                selectedCinema = "ALL"
                            }
                            ForEach(allCities(), id: \.self) { c in
                                Button(c) {
                                    selectedCity = c
                                    if selectedCinema != "ALL" && !availableCinemas(forCity: c).contains(selectedCinema) {
                                        selectedCinema = "ALL"
                                    }
                                }
                            }
                        } label: {
                            AnalyticsFilterChip(
                                title: selectedCity == "ALL" ? "City: ALL" : selectedCity,
                                active: selectedCity != "ALL"
                            )
                        }

                        Menu {
                            Button("Cinema: ALL") { selectedCinema = "ALL" }
                            ForEach(availableCinemas(forCity: selectedCity), id: \.self) { cin in
                                Button(cin) { selectedCinema = cin }
                            }
                        } label: {
                            AnalyticsFilterChip(
                                title: selectedCinema == "ALL" ? "Cinema: ALL" : selectedCinema,
                                active: selectedCinema != "ALL"
                            )
                        }

                        Button {
                            showMoviePicker = true
                        } label: {
                            AnalyticsFilterChip(
                                title: selectedMovie == "ALL" ? "Movie: ALL" : selectedMovie,
                                active: selectedMovie != "ALL"
                            )
                        }
                    }

                    // Row 2: Slot | Days | Sort
                    HStack(spacing: 5) {
                        Menu {
                            ForEach(AnalyticsSlotFilter.allCases) { slot in
                                Button(slot == .all ? "Slot: ALL" : slot.rawValue) { selectedSlot = slot }
                            }
                        } label: {
                            AnalyticsFilterChip(
                                title: selectedSlot == .all ? "Slot: ALL" : selectedSlot.rawValue,
                                active: selectedSlot != .all
                            )
                        }

                        Menu {
                            Button("Days: ALL") { selectedDayNum = 0 }
                            ForEach(1...15, id: \.self) { d in
                                Button("Day \(d)") { selectedDayNum = d }
                            }
                        } label: {
                            AnalyticsFilterChip(
                                title: selectedDayNum == 0 ? "Days: ALL" : "Day \(selectedDayNum)",
                                active: selectedDayNum != 0
                            )
                        }

                        Menu {
                            ForEach(AnalyticsSortMetric.allCases) { metric in
                                Button("Sort: \(metric.rawValue)") {
                                    DispatchQueue.main.async {
                                        sortMetric = metric
                                    }
                                }
                            }
                        } label: {
                            AnalyticsFilterChip(
                                title: "Sort: \(sortMetric.rawValue)",
                                active: sortMetric != .gross
                            )
                        }
                    }
                }

                // 5. Range Pills Row
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(AnalyticsRangePreset.allCases) { preset in
                            Button {
                                rangePreset = preset
                                selectedDate = "ALL"
                                selectedEndDate = nil
                                pickedCalDate = nil
                            } label: {
                                Text(preset.rawValue)
                                    .font(.system(size: 11.5, weight: .bold))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 12)
                                    .frame(height: 28)
                                    .background(rangePreset == preset && selectedDate == "ALL" ? Color(hex: "#059669") : Color(hex: "#161B26"))
                                    .cornerRadius(14)
                            }
                        }
                    }
                }

                // 6. 6 Tabs
                HStack(spacing: 4) {
                    let tabTitles = ["Movies", "Calendar", "Slots", "BO vs ONL", "Cinemas", "Cities"]
                    ForEach(0..<tabTitles.count, id: \.self) { idx in
                        Button {
                            selectedTab = idx
                        } label: {
                            Text(tabTitles[idx])
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(selectedTab == idx ? .white : Color(hex: "#D1D5DB"))
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                                .frame(maxWidth: .infinity)
                                .frame(height: 30)
                                .background(selectedTab == idx ? Color(hex: "#2563EB") : Color(hex: "#161B26"))
                                .cornerRadius(7)
                        }
                    }
                }

                // 7. Tab Content (Only compute heavy tab-specific data for the active tab)
                Group {
                    switch selectedTab {
                    case 0:
                        AnalyticsMoviesTab(
                            shows: shows,
                            allShowsForTrajectory: storage.cachedShowsList,
                            totalGross: totalGross,
                            sortMetric: sortMetric,
                            onSelectShow: onSelectShow
                        )
                    case 1:
                        CalendarPanelView(
                            shows: filteredShows(applyDateRange: false),
                            availableDates: storage.availableDates,
                            sortMetric: sortMetric,
                            pickedCalDate: $pickedCalDate,
                            rangeStartDate: $selectedDate,
                            rangeEndDate: $selectedEndDate,
                            onSelectShow: onSelectShow
                        )
                    case 2:
                        AnalyticsSlotsTab(
                            shows: shows,
                            totalGross: totalGross,
                            sortMetric: sortMetric,
                            onSelectShow: onSelectShow
                        )
                    case 3:
                        AnalyticsChannelTab(shows: shows)
                    case 4:
                        AnalyticsCinemasTab(
                            shows: shows,
                            sortMetric: sortMetric,
                            onSelectShow: onSelectShow
                        )
                    default:
                        AnalyticsCitiesTab(
                            shows: shows,
                            sortMetric: sortMetric,
                            onSelectShow: onSelectShow
                        )
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 4)

            if isImporting {
                Color.black.opacity(0.65).ignoresSafeArea()
                ProgressView("Importing QFX data...")
                    .padding(22)
                    .background(Color(hex: "#131926"))
                    .cornerRadius(12)
            }
        }
        .background(Color(hex: "#0B0F17").ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showDateCalendar) {
            CalendarModalView(
                selectedDate: $selectedDate,
                rangeEndDate: $selectedEndDate,
                cachedDates: storage.availableDates,
                allowAllOption: true,
                allowRangeOption: true
            )
            .presentationDetents([.medium])
        }
        .sheet(isPresented: $showMoviePicker) {
            MoviePickerModalView(
                selectedMovie: $selectedMovie,
                scopedShows: moviePickerScopedShows(),
                allShows: storage.cachedShowsList
            ) { pickedMovie, usedAllScope in
                if usedAllScope && pickedMovie != "ALL" {
                    let inScope = moviePickerScopedShows().contains {
                        $0.movie.trimmingCharacters(in: .whitespacesAndNewlines) == pickedMovie
                    }
                    if !inScope {
                        rangePreset = .all
                        selectedDate = "ALL"
                        selectedEndDate = nil
                        selectedCity = "ALL"
                        selectedCinema = "ALL"
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showCopyPicker) {
            CopyDocumentPicker { urls in
                showCopyPicker = false
                guard !urls.isEmpty else { return }
                isImporting = true
                Task {
                    let msg = await storage.importPickedURLs(urls)
                    isImporting = false
                    importAlertMsg = msg
                }
            }
        }
        .sheet(isPresented: $showShareSheet) {
            ShareActivitySheet(items: shareItems)
        }
        .alert("QFX Analytics", isPresented: Binding(
            get: { importAlertMsg != nil },
            set: { if !$0 { importAlertMsg = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(importAlertMsg ?? "")
        }
        .task {
            await storage.refreshCache()
        }
    }

    @ViewBuilder
    private func cityWatchlistBanner(dateShows: [ShowRecord]) -> some View {
        let cities = allCities()
        let activeWatchlist = watchlist.isEmpty ? (cities.first.map { [$0] } ?? []) : watchlist

        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("📌 CITY WATCHLIST (Date-Only • Ignores Other Filters)")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundColor(Color(hex: "#FBBF24"))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Spacer()
                Menu {
                    ForEach(cities, id: \.self) { city in
                        Button(watchlist.contains(city) ? "✓ \(city)" : "+ \(city)") {
                            toggleWatchlist(city)
                        }
                    }
                } label: {
                    Text("+/- City")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundColor(Color(hex: "#FBBF24"))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color(hex: "#292014"))
                        .cornerRadius(6)
                }
            }

            if activeWatchlist.isEmpty {
                Text("Tap '+/- City' to add cities to your watchlist.")
                    .font(.system(size: 10.5))
                    .foregroundColor(Color(hex: "#9CA3AF"))
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(activeWatchlist, id: \.self) { wCity in
                            let cShows = dateShows.filter { $0.city.caseInsensitiveCompare(wCity) == .orderedSame }
                            let cGross = cShows.reduce(0.0) { $0 + $1.gross_npr }
                            let cSold = cShows.reduce(0) { $0 + $1.sold }
                            let cCap = cShows.reduce(0) { $0 + $1.capacity }
                            let cBO = cShows.reduce(0) { $0 + $1.boxoffice_sold }
                            let cONL = cShows.reduce(0) { $0 + $1.online_sold }
                            let cOcc = cCap > 0 ? (Double(cSold) / Double(cCap)) * 100.0 : 0.0
                            let cAtp = cSold > 0 ? Int((cGross / Double(cSold)).rounded()) : 0
                            let cOnlPct = (cBO + cONL) > 0 ? Int((Double(cONL) / Double(cBO + cONL) * 100.0).rounded()) : 0
                            let cinemaBreakdown = AnalyticsAggregator.aggregate(shows: cShows, by: \.cinema, sortBy: sortMetric)

                            VStack(alignment: .leading, spacing: 2) {
                                Text("🏢 \(wCity): NPR \(QFXHelpers.fmtNp(cGross)) • \(QFXHelpers.fmtNp(cSold))/\(QFXHelpers.fmtNp(cCap)) (\(String(format: "%.1f", cOcc))%) • ATP \(cAtp) • ONL \(cOnlPct)%")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(.white)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.72)

                                if cinemaBreakdown.isEmpty {
                                    Text("   No shows in selected date range")
                                        .font(.system(size: 10))
                                        .foregroundColor(Color(hex: "#9CA3AF"))
                                } else {
                                    let cinLine = cinemaBreakdown.map { cin in
                                        "\(cin.key): NPR \(QFXHelpers.fmtNp(cin.gross)) (\(QFXHelpers.fmtNp(cin.sold))/\(QFXHelpers.fmtNp(cin.cap)), \(String(format: "%.0f", cin.occ))%)"
                                    }.joined(separator: "  •  ")

                                    Text("   \(cinLine)")
                                        .font(.system(size: 10))
                                        .foregroundColor(Color(hex: "#D1D5DB"))
                                        .lineLimit(2)
                                }
                            }
                        }
                    }
                }
                .frame(maxHeight: activeWatchlist.count > 1 ? 82 : 46)
            }
        }
        .padding(9)
        .background(Color(hex: "#191512"))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(hex: "#78350F"), lineWidth: 1))
        .cornerRadius(10)
    }

    private func toggleWatchlist(_ city: String) {
        var current = watchlist
        if let idx = current.firstIndex(where: { $0.caseInsensitiveCompare(city) == .orderedSame }) {
            current.remove(at: idx)
        } else {
            current.append(city)
        }
        watchlistRaw = current.joined(separator: ", ")
    }

    private func resetAllFilters() {
        rangePreset = .all
        selectedDate = "ALL"
        selectedEndDate = nil
        selectedCity = "ALL"
        selectedCinema = "ALL"
        selectedMovie = "ALL"
        selectedSlot = .all
        selectedDayNum = 0
        sortMetric = .gross
        pickedCalDate = nil
    }

    private func allCities() -> [String] {
        Array(Set(storage.cachedShowsList.map(\.city).filter { !$0.isEmpty })).sorted()
    }

    private func availableCinemas(forCity city: String) -> [String] {
        let base = city == "ALL"
            ? storage.cachedShowsList
            : storage.cachedShowsList.filter { $0.city == city }
        return Array(Set(base.map(\.cinema).filter { !$0.isEmpty })).sorted()
    }

    private func moviePickerScopedShows() -> [ShowRecord] {
        let allowedDates = allowedDateSet()
        return storage.cachedShowsList.filter { s in
            if let allowed = allowedDates, !allowed.contains(s.date) { return false }
            if selectedCity != "ALL" && s.city != selectedCity { return false }
            if selectedCinema != "ALL" && s.cinema != selectedCinema { return false }
            return true
        }
    }

    private func allowedDateSet() -> Set<String>? {
        if selectedDate != "ALL" {
            if let end = selectedEndDate, end.count == 10, end != selectedDate {
                return Set(QFXScraperEngine.expandDateRange(start: selectedDate, end: end))
            }
            return [selectedDate]
        }
        let sortedDates = Array(storage.availableDates).sorted(by: >)
        switch rangePreset {
        case .all:
            return nil
        case .today:
            let today = QFXHelpers.todayString()
            if storage.availableDates.contains(today) { return [today] }
            return sortedDates.first.map { [$0] } ?? []
        case .weekly, .last7:
            return Set(sortedDates.prefix(7))
        case .last15:
            return Set(sortedDates.prefix(15))
        case .monthly, .last30:
            return Set(sortedDates.prefix(30))
        }
    }

    private func dateOnlyShows() -> [ShowRecord] {
        guard let allowed = allowedDateSet() else {
            return storage.cachedShowsList
        }
        return storage.cachedShowsList.filter { allowed.contains($0.date) }
    }

    private func filteredShows(applyDateRange: Bool) -> [ShowRecord] {
        let allowedDates = applyDateRange ? allowedDateSet() : nil
        let dayIndexMap = selectedDayNum > 0 ? AnalyticsAggregator.movieDayIndexMap(allShows: storage.cachedShowsList) : [:]

        return storage.cachedShowsList.filter { s in
            if let allowed = allowedDates, !allowed.contains(s.date) { return false }
            if selectedCity != "ALL" && s.city != selectedCity { return false }
            if selectedCinema != "ALL" && s.cinema != selectedCinema { return false }
            if selectedMovie != "ALL" && s.movie != selectedMovie { return false }
            if selectedSlot != .all && AnalyticsSlotFilter.classify(timeStr: s.show_time) != selectedSlot { return false }
            if selectedDayNum > 0 {
                let mKey = s.movie.trimmingCharacters(in: .whitespacesAndNewlines)
                if dayIndexMap[mKey]?[s.date] != selectedDayNum { return false }
            }
            return true
        }
    }

    private func copyAnalyticsReport(shows: [ShowRecord]) {
        let totalGross = shows.reduce(0.0) { $0 + $1.gross_npr }
        let totalNet = shows.reduce(0.0) { $0 + $1.net_npr }
        let totalSold = shows.reduce(0) { $0 + $1.sold }
        let totalCap = shows.reduce(0) { $0 + $1.capacity }
        let totalBO = shows.reduce(0) { $0 + $1.boxoffice_sold }
        let totalONL = shows.reduce(0) { $0 + $1.online_sold }
        let occ = totalCap > 0 ? Double(totalSold) / Double(totalCap) * 100.0 : 0.0
        let days = Set(shows.map(\.date)).count

        var lines = [
            "📈 QFX Cumulative Analytics (\(activeRangeTitle) | City: \(selectedCity) | Cinema: \(selectedCinema))",
            "Days: \(days) | Shows: \(shows.count) | Tickets: \(QFXHelpers.fmtNp(totalSold))/\(QFXHelpers.fmtNp(totalCap)) (\(String(format: "%.1f", occ))%)",
            "Cumulative Gross: NPR \(QFXHelpers.fmtNp(totalGross)) (Net: \(QFXHelpers.fmtNp(totalNet)))",
            "BO: \(QFXHelpers.fmtNp(totalBO)) vs Online: \(QFXHelpers.fmtNp(totalONL))",
            ""
        ]
        for (idx, item) in AnalyticsAggregator.aggregate(shows: shows, by: \.movie, sortBy: sortMetric).enumerated() {
            lines.append("#\(idx + 1) \(item.key) (\(item.activeDays)d): NPR \(QFXHelpers.fmtNp(item.gross)) • \(QFXHelpers.fmtNp(item.sold)) tix (\(String(format: "%.1f", item.occ))%) • ONL \(item.onlPct)%")
        }
        UIPasteboard.general.string = lines.joined(separator: "\n")
        copiedBanner = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            copiedBanner = false
        }
    }

    private func exportCard4x5(shows: [ShowRecord], spanText: String) {
        let totalGross = shows.reduce(0.0) { $0 + $1.gross_npr }
        let totalNet = shows.reduce(0.0) { $0 + $1.net_npr }
        let totalSold = shows.reduce(0) { $0 + $1.sold }
        let totalCap = shows.reduce(0) { $0 + $1.capacity }
        let totalBO = shows.reduce(0) { $0 + $1.boxoffice_sold }
        let totalONL = shows.reduce(0) { $0 + $1.online_sold }
        let topMovies = AnalyticsAggregator.aggregate(shows: shows, by: \.movie, sortBy: .gross)
        let titleLabel = selectedDate != "ALL"
            ? activeRangeTitle
            : "\(rangePreset.rawValue) • \(selectedCinema != "ALL" ? selectedCinema : selectedCity)"

        if let url = AnalyticsAggregator.renderExecutiveCard4x5(
            titleRange: titleLabel,
            dateSpan: spanText,
            totalGross: totalGross,
            totalNet: totalNet,
            totalSold: totalSold,
            totalCap: totalCap,
            totalShows: shows.count,
            totalBO: totalBO,
            totalONL: totalONL,
            topMovies: topMovies
        ) {
            shareItems = [url]
            showShareSheet = true
        }
    }

    private func exportCSV(shows: [ShowRecord]) {
        var rows = ["rank,movie,active_days,shows,sold,capacity,occupancy_pct,gross_npr,net_npr,gross_per_show,atp,bo_sold,onl_sold,onl_pct"]
        let ranked = AnalyticsAggregator.aggregate(shows: shows, by: \.movie, sortBy: sortMetric)
        for (idx, m) in ranked.enumerated() {
            let safeMovie = "\"\(m.key.replacingOccurrences(of: "\"", with: "\"\""))\""
            rows.append("\(idx + 1),\(safeMovie),\(m.activeDays),\(m.shows),\(m.sold),\(m.cap),\(String(format: "%.1f", m.occ)),\(Int(m.gross)),\(Int(m.net)),\(Int(m.grossPerShow)),\(m.atp),\(m.bo),\(m.onl),\(m.onlPct)")
        }
        let csvURL = FileManager.default.temporaryDirectory.appendingPathComponent("qfx_analytics_export.csv")
        try? rows.joined(separator: "\n").data(using: .utf8)?.write(to: csvURL)
        shareItems = [csvURL]
        showShareSheet = true
    }
}

struct AnalyticsTopBtn: View {
    let title: String
    let bg: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(maxWidth: .infinity)
                .frame(height: 30)
                .background(Color(hex: bg))
                .cornerRadius(7)
        }
    }
}

struct AnalyticsFilterChip: View {
    let title: String
    let active: Bool

    var body: some View {
        Text(title)
            .font(.system(size: 11, weight: .bold))
            .foregroundColor(.white)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity)
            .frame(height: 27)
            .background(active ? Color(hex: "#1D4ED8") : Color(hex: "#161B26"))
            .cornerRadius(7)
    }
}