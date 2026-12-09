import SwiftUI

struct AnalyticsView: View {
    let onSelectShow: (ShowRecord) -> Void

    @ObservedObject private var storage = QFXStorage.shared
    @StateObject private var vm = AnalyticsViewModel()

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
        if vm.selectedDate == "ALL" {
            return "Date: ALL"
        }
        if let end = vm.selectedEndDate, end.count == 10, end != vm.selectedDate {
            let bounds = [vm.selectedDate, end].sorted()
            return "\(bounds[0].suffix(5))→\(bounds[1].suffix(5))"
        }
        return "Date: \(vm.selectedDate.suffix(5))"
    }

    private var activeRangeTitle: String {
        if vm.selectedDate == "ALL" {
            return vm.rangePreset.rawValue
        }
        if let end = vm.selectedEndDate, end.count == 10, end != vm.selectedDate {
            let bounds = [vm.selectedDate, end].sorted()
            return "\(bounds[0]) → \(bounds[1])"
        }
        return vm.selectedDate
    }

    var body: some View {
        ZStack {
            VStack(spacing: 7) {
                let kpi = vm.kpi
                let spanText = kpi.minDate.isEmpty
                    ? "No dates"
                    : "[\(kpi.minDate) → \(kpi.maxDate)]"

                // 1. Top Action Buttons Bar
                HStack(spacing: 5) {
                    AnalyticsTopBtn(title: "Folder", bg: "#2563EB") {
                        showCopyPicker = true
                    }
                    AnalyticsTopBtn(title: "Reload", bg: "#1F2937") {
                        Task {
                            await vm.syncAndReload(
                                storage: storage,
                                watchlistCities: watchlist,
                                forceRefreshStorage: true
                            )
                        }
                    }
                    AnalyticsTopBtn(title: "Reset", bg: "#1F2937") {
                        vm.resetFilters(watchlistCities: watchlist)
                    }
                    AnalyticsTopBtn(title: copiedBanner ? "Copied!" : "Copy", bg: "#1F2937") {
                        Task { await copyAnalyticsReport() }
                    }
                    AnalyticsTopBtn(title: "Card 4:5", bg: "#7C3AED") {
                        Task { await exportCard4x5(spanText: spanText) }
                    }
                    AnalyticsTopBtn(title: "CSV", bg: "#059669") {
                        Task { await exportCSV() }
                    }
                }

                // 2. Cumulative Gross KPI Card (Driven by SQLite)
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text("Cumulative Gross: NPR \(QFXHelpers.fmtNp(kpi.grossNPR)) (Net: \(QFXHelpers.fmtNp(kpi.netNPR)))")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(Color(hex: "#34D399"))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        if vm.isQuerying {
                            Spacer()
                            ProgressView()
                                .tint(Color(hex: "#60A5FA"))
                                .scaleEffect(0.65)
                        }
                    }

                    Text("\(kpi.dayCount) day(s) \(spanText) • \(QFXHelpers.fmtNp(kpi.showCount)) shows • \(QFXHelpers.fmtNp(kpi.sold))/\(QFXHelpers.fmtNp(kpi.capacity)) tix (\(String(format: "%.1f", kpi.occupancyPct))%) • ATP \(kpi.atp)")
                        .font(.system(size: 10.5))
                        .foregroundColor(Color(hex: "#D1D5DB"))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)

                    Text("BO: \(QFXHelpers.fmtNp(kpi.boSold)) (\(String(format: "%.1f", kpi.boPct))%) vs Online: \(QFXHelpers.fmtNp(kpi.onlSold)) (\(String(format: "%.1f", kpi.onlPct))%) • SQLite Indexed")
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

                // 3. City Watchlist Card
                cityWatchlistBanner()

                // 4. Two-Row Filter Chips
                VStack(spacing: 5) {
                    HStack(spacing: 5) {
                        Button {
                            showDateCalendar = true
                        } label: {
                            AnalyticsFilterChip(
                                title: dateChipLabel,
                                active: vm.selectedDate != "ALL"
                            )
                        }

                        Menu {
                            Button("City: ALL") {
                                vm.selectedCity = "ALL"
                                vm.selectedCinema = "ALL"
                                vm.scheduleQuery(watchlistCities: watchlist)
                            }
                            ForEach(vm.availableCities, id: \.self) { c in
                                Button(c) {
                                    vm.selectedCity = c
                                    if vm.selectedCinema != "ALL" && !vm.cinemasForSelectedCity().contains(vm.selectedCinema) {
                                        vm.selectedCinema = "ALL"
                                    }
                                    vm.scheduleQuery(watchlistCities: watchlist)
                                }
                            }
                        } label: {
                            AnalyticsFilterChip(
                                title: vm.selectedCity == "ALL" ? "City: ALL" : vm.selectedCity,
                                active: vm.selectedCity != "ALL"
                            )
                        }

                        Menu {
                            Button("Cinema: ALL") {
                                vm.selectedCinema = "ALL"
                                vm.scheduleQuery(watchlistCities: watchlist)
                            }
                            ForEach(vm.cinemasForSelectedCity(), id: \.self) { cin in
                                Button(cin) {
                                    vm.selectedCinema = cin
                                    vm.scheduleQuery(watchlistCities: watchlist)
                                }
                            }
                        } label: {
                            AnalyticsFilterChip(
                                title: vm.selectedCinema == "ALL" ? "Cinema: ALL" : vm.selectedCinema,
                                active: vm.selectedCinema != "ALL"
                            )
                        }

                        Button {
                            showMoviePicker = true
                        } label: {
                            AnalyticsFilterChip(
                                title: vm.selectedMovie == "ALL" ? "Movie: ALL" : vm.selectedMovie,
                                active: vm.selectedMovie != "ALL"
                            )
                        }
                    }

                    // Row 2: Slot | Days | Sort
                    HStack(spacing: 5) {
                        Menu {
                            ForEach(AnalyticsSlotFilter.allCases) { slot in
                                Button(slot == .all ? "Slot: ALL" : slot.rawValue) {
                                    vm.selectedSlot = slot
                                    vm.scheduleQuery(watchlistCities: watchlist)
                                }
                            }
                        } label: {
                            AnalyticsFilterChip(
                                title: vm.selectedSlot == .all ? "Slot: ALL" : vm.selectedSlot.rawValue,
                                active: vm.selectedSlot != .all
                            )
                        }

                        Menu {
                            Button("Days: ALL") {
                                vm.selectedDayNum = 0
                                vm.scheduleQuery(watchlistCities: watchlist)
                            }
                            ForEach(1...15, id: \.self) { d in
                                Button("Day \(d)") {
                                    vm.selectedDayNum = d
                                    vm.scheduleQuery(watchlistCities: watchlist)
                                }
                            }
                        } label: {
                            AnalyticsFilterChip(
                                title: vm.selectedDayNum == 0 ? "Days: ALL" : "Day \(vm.selectedDayNum)",
                                active: vm.selectedDayNum != 0
                            )
                        }

                        Menu {
                            ForEach(AnalyticsSortMetric.allCases) { metric in
                                Button("Sort: \(metric.rawValue)") {
                                    vm.sortMetric = metric
                                    vm.moviePageLimit = 40
                                    vm.scheduleQuery(watchlistCities: watchlist)
                                }
                            }
                        } label: {
                            AnalyticsFilterChip(
                                title: "Sort: \(vm.sortMetric.rawValue)",
                                active: vm.sortMetric != .gross
                            )
                        }
                    }
                }

                // 5. Range Pills Row
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(AnalyticsRangePreset.allCases) { preset in
                            Button {
                                vm.rangePreset = preset
                                vm.selectedDate = "ALL"
                                vm.selectedEndDate = nil
                                vm.pickedCalDate = nil
                                vm.scheduleQuery(watchlistCities: watchlist)
                            } label: {
                                Text(preset.rawValue)
                                    .font(.system(size: 11.5, weight: .bold))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 12)
                                    .frame(height: 28)
                                    .background(vm.rangePreset == preset && vm.selectedDate == "ALL" ? Color(hex: "#059669") : Color(hex: "#161B26"))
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
                            vm.selectedTab = idx
                            vm.scheduleQuery(watchlistCities: watchlist)
                        } label: {
                            Text(tabTitles[idx])
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(vm.selectedTab == idx ? .white : Color(hex: "#D1D5DB"))
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                                .frame(maxWidth: .infinity)
                                .frame(height: 30)
                                .background(vm.selectedTab == idx ? Color(hex: "#2563EB") : Color(hex: "#161B26"))
                                .cornerRadius(7)
                        }
                    }
                }

                // 7. Tab Content (Driven by SQLite ViewModel)
                Group {
                    switch vm.selectedTab {
                    case 0:
                        SQLAnalyticsMoviesTab(
                            rankedMovies: vm.rankedMovies,
                            totalGross: kpi.grossNPR,
                            totalMovieCount: kpi.showCount,
                            sortMetric: vm.sortMetric,
                            allShowsForTrajectory: storage.cachedShowsList,
                            onLoadMore: {
                                vm.loadMoreMovies(watchlistCities: watchlist)
                            },
                            onSelectShow: onSelectShow
                        )
                    case 1:
                        CalendarPanelView(
                            shows: storage.cachedShowsList,
                            availableDates: Set(vm.availableDates),
                            sortMetric: vm.sortMetric,
                            pickedCalDate: $vm.pickedCalDate,
                            rangeStartDate: $vm.selectedDate,
                            rangeEndDate: $vm.selectedEndDate,
                            onSelectShow: onSelectShow
                        )
                    case 2:
                        SQLAnalyticsRankedListTab(
                            heading: "Time Slot Breakdown (\(vm.sortMetric.rawValue))",
                            rows: vm.rankedSlots,
                            totalGross: kpi.grossNPR,
                            sortMetric: vm.sortMetric
                        )
                    case 3:
                        SQLAnalyticsChannelTab(kpi: kpi)
                    case 4:
                        SQLAnalyticsRankedListTab(
                            heading: "Cinema Leaderboard (\(vm.sortMetric.rawValue))",
                            rows: vm.rankedCinemas,
                            totalGross: kpi.grossNPR,
                            sortMetric: vm.sortMetric
                        )
                    default:
                        SQLAnalyticsRankedListTab(
                            heading: "City Leaderboard (\(vm.sortMetric.rawValue))",
                            rows: vm.rankedCities,
                            totalGross: kpi.grossNPR,
                            sortMetric: vm.sortMetric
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
        .sheet(isPresented: $showDateCalendar, onDismiss: {
            vm.scheduleQuery(watchlistCities: watchlist)
        }) {
            CalendarModalView(
                selectedDate: $vm.selectedDate,
                rangeEndDate: $vm.selectedEndDate,
                cachedDates: Set(vm.availableDates),
                allowAllOption: true,
                allowRangeOption: true
            )
            .presentationDetents([.medium])
        }
        .sheet(isPresented: $showMoviePicker, onDismiss: {
            vm.scheduleQuery(watchlistCities: watchlist)
        }) {
            MoviePickerModalView(
                selectedMovie: $vm.selectedMovie,
                scopedShows: storage.cachedShowsList,
                allShows: storage.cachedShowsList
            ) { pickedMovie, usedAllScope in
                if usedAllScope && pickedMovie != "ALL" {
                    vm.rangePreset = .all
                    vm.selectedDate = "ALL"
                    vm.selectedEndDate = nil
                    vm.selectedCity = "ALL"
                    vm.selectedCinema = "ALL"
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
                    await vm.syncAndReload(storage: storage, watchlistCities: watchlist)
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
            await vm.syncAndReload(storage: storage, watchlistCities: watchlist)
        }
    }

    @ViewBuilder
    private func cityWatchlistBanner() -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("📌 CITY WATCHLIST (Date-Only • SQLite Indexed)")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundColor(Color(hex: "#FBBF24"))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Spacer()
                Menu {
                    ForEach(vm.availableCities, id: \.self) { city in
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

            if vm.watchlistSummaries.isEmpty {
                Text("Tap '+/- City' to add cities to your watchlist.")
                    .font(.system(size: 10.5))
                    .foregroundColor(Color(hex: "#9CA3AF"))
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(vm.watchlistSummaries) { item in
                            VStack(alignment: .leading, spacing: 2) {
                                Text("🏢 \(item.city): NPR \(QFXHelpers.fmtNp(item.gross)) • \(QFXHelpers.fmtNp(item.sold))/\(QFXHelpers.fmtNp(item.cap)) (\(String(format: "%.1f", item.occ))%) • ATP \(item.atp) • ONL \(item.onlPct)%")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(.white)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.72)

                                if item.cinemas.isEmpty {
                                    Text("   No shows in selected date range")
                                        .font(.system(size: 10))
                                        .foregroundColor(Color(hex: "#9CA3AF"))
                                } else {
                                    let cinLine = item.cinemas.map { cin in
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
                .frame(maxHeight: vm.watchlistSummaries.count > 1 ? 82 : 46)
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
        vm.scheduleQuery(watchlistCities: watchlist)
    }

    private func copyAnalyticsReport() async {
        let kpi = vm.kpi
        let ranked = await vm.exportAllRankedMoviesForReport()

        var lines = [
            "📈 QFX Cumulative Analytics (\(activeRangeTitle) | City: \(vm.selectedCity) | Cinema: \(vm.selectedCinema))",
            "Days: \(kpi.dayCount) | Shows: \(kpi.showCount) | Tickets: \(QFXHelpers.fmtNp(kpi.sold))/\(QFXHelpers.fmtNp(kpi.capacity)) (\(String(format: "%.1f", kpi.occupancyPct))%)",
            "Cumulative Gross: NPR \(QFXHelpers.fmtNp(kpi.grossNPR)) (Net: \(QFXHelpers.fmtNp(kpi.netNPR)))",
            "BO: \(QFXHelpers.fmtNp(kpi.boSold)) vs Online: \(QFXHelpers.fmtNp(kpi.onlSold))",
            ""
        ]
        for (idx, item) in ranked.enumerated() {
            lines.append("#\(idx + 1) \(item.key) (\(item.activeDays)d): NPR \(QFXHelpers.fmtNp(item.gross)) • \(QFXHelpers.fmtNp(item.sold)) tix (\(String(format: "%.1f", item.occ))%) • ONL \(item.onlPct)%")
        }
        UIPasteboard.general.string = lines.joined(separator: "\n")
        copiedBanner = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            copiedBanner = false
        }
    }

    private func exportCard4x5(spanText: String) async {
        let kpi = vm.kpi
        let ranked = await vm.exportAllRankedMoviesForReport()
        let mappedTop = ranked.prefix(10).map { r in
            AnalyticsGroupItem(
                key: r.key,
                activeDays: r.activeDays,
                shows: r.shows,
                sold: r.sold,
                cap: r.cap,
                gross: r.gross,
                net: r.net,
                bo: r.bo,
                onl: r.onl,
                boGross: r.boGross,
                onlGross: r.onlGross
            )
        }
        let titleLabel = vm.selectedDate != "ALL"
            ? activeRangeTitle
            : "\(vm.rangePreset.rawValue) • \(vm.selectedCinema != "ALL" ? vm.selectedCinema : vm.selectedCity)"

        if let url = AnalyticsAggregator.renderExecutiveCard4x5(
            titleRange: titleLabel,
            dateSpan: spanText,
            totalGross: kpi.grossNPR,
            totalNet: kpi.netNPR,
            totalSold: kpi.sold,
            totalCap: kpi.capacity,
            totalShows: kpi.showCount,
            totalBO: kpi.boSold,
            totalONL: kpi.onlSold,
            topMovies: mappedTop
        ) {
            shareItems = [url]
            showShareSheet = true
        }
    }

    private func exportCSV() async {
        var rows = ["rank,movie,active_days,shows,sold,capacity,occupancy_pct,gross_npr,net_npr,gross_per_show,atp,bo_sold,onl_sold,onl_pct"]
        let ranked = await vm.exportAllRankedMoviesForReport()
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

// MARK: - Lightweight SQL-Backed Tab Views

struct SQLAnalyticsMoviesTab: View {
    let rankedMovies: [SQLRankedGroupRow]
    let totalGross: Double
    let totalMovieCount: Int
    let sortMetric: AnalyticsSortMetric
    let allShowsForTrajectory: [ShowRecord]
    let onLoadMore: () -> Void
    let onSelectShow: (ShowRecord) -> Void

    @State private var trajectoryMovie: String? = nil

    private func metricVal(_ row: SQLRankedGroupRow) -> Double {
        switch sortMetric {
        case .gross: return row.gross
        case .tickets: return Double(row.sold)
        case .occupancy: return row.occ
        case .atp: return Double(row.atp)
        case .shows: return Double(row.shows)
        case .onlineShare: return Double(row.onlPct)
        }
    }

    private func formattedMetric(_ row: SQLRankedGroupRow) -> String {
        switch sortMetric {
        case .gross: return "NPR \(QFXHelpers.fmtNp(row.gross))"
        case .tickets: return "\(QFXHelpers.fmtNp(row.sold)) tix"
        case .occupancy: return "\(String(format: "%.1f", row.occ))%"
        case .atp: return "NPR \(row.atp)"
        case .shows: return "\(row.shows) sh"
        case .onlineShare: return "\(row.onlPct)% ONL"
        }
    }

    var body: some View {
        let maxVal = max(0.001, rankedMovies.first.map { metricVal($0) } ?? 1.0)

        ScrollView {
            LazyVStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(sortMetric.chartHeading)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(.white)
                    Text("SQLite Indexed • Tap any movie for Day 1–N trajectory & seat maps")
                        .font(.system(size: 11))
                        .foregroundColor(Color(hex: "#9CA3AF"))

                    if rankedMovies.isEmpty {
                        Text("No movie records match the current filters.")
                            .font(.system(size: 12))
                            .foregroundColor(Color(hex: "#9CA3AF"))
                            .padding(.vertical, 8)
                    } else {
                        ForEach(rankedMovies.prefix(7)) { item in
                            let pct = CGFloat(min(1.0, max(0.04, metricVal(item) / maxVal)))
                            Button {
                                trajectoryMovie = item.key
                            } label: {
                                HStack(spacing: 8) {
                                    Text(item.key)
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundColor(Color(hex: "#E5E7EB"))
                                        .lineLimit(1)
                                        .frame(width: 96, alignment: .leading)

                                    ZStack(alignment: .leading) {
                                        RoundedRectangle(cornerRadius: 4)
                                            .fill(Color(hex: "#1F2937"))
                                            .frame(height: 12)
                                        RoundedRectangle(cornerRadius: 4)
                                            .fill(Color(hex: "#10B981"))
                                            .frame(height: 12)
                                            .scaleEffect(x: pct, y: 1.0, anchor: .leading)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)

                                    Text(formattedMetric(item))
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

                ForEach(Array(rankedMovies.enumerated()), id: \.element.id) { idx, item in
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

                if rankedMovies.count >= 40 {
                    Button(action: onLoadMore) {
                        Text("Load Next 50 Movies")
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 38)
                            .background(Color(hex: "#1F2937"))
                            .cornerRadius(10)
                    }
                }
            }
            .padding(.bottom, 16)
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
}

struct SQLAnalyticsRankedListTab: View {
    let heading: String
    let rows: [SQLRankedGroupRow]
    let totalGross: Double
    let sortMetric: AnalyticsSortMetric

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 8) {
                Text(heading)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)

                ForEach(Array(rows.enumerated()), id: \.element.id) { idx, item in
                    let share = totalGross > 0 ? (item.gross / totalGross) * 100.0 : 0.0
                    VStack(alignment: .leading, spacing: 4) {
                        Text("#\(idx + 1) \(item.key) (\(String(format: "%.1f", share))% share • \(item.activeDays)d)")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(.white)
                        Text("NPR \(QFXHelpers.fmtNp(item.gross)) (\(QFXHelpers.fmtNp(item.grossPerShow))/show) • \(QFXHelpers.fmtNp(item.sold))/\(QFXHelpers.fmtNp(item.cap)) tix (\(String(format: "%.1f", item.occ))%) • ATP \(item.atp) • ONL \(item.onlPct)%")
                            .font(.system(size: 11.5))
                            .foregroundColor(Color(hex: "#9CA3AF"))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(Color(hex: "#161B26"))
                    .cornerRadius(10)
                }
            }
            .padding(.bottom, 16)
        }
    }
}

struct SQLAnalyticsChannelTab: View {
    let kpi: SQLKPIResult

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("Box Office vs Online Split")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(.white)

                VStack(alignment: .leading, spacing: 6) {
                    Text("🎟️ Box Office (Counter): \(QFXHelpers.fmtNp(kpi.boSold)) tix (\(String(format: "%.1f", kpi.boPct))%) • NPR \(QFXHelpers.fmtNp(kpi.boGross))")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(Color(hex: "#F87171"))

                    Text("📱 Online / App / Web: \(QFXHelpers.fmtNp(kpi.onlSold)) tix (\(String(format: "%.1f", kpi.onlPct))%) • NPR \(QFXHelpers.fmtNp(kpi.onlGross))")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(Color(hex: "#60A5FA"))

                    if kpi.otherSold > 0 {
                        Text("🔹 Other / Unclassified: \(QFXHelpers.fmtNp(kpi.otherSold)) tix")
                            .font(.system(size: 12))
                            .foregroundColor(Color(hex: "#9CA3AF"))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(Color(hex: "#161B26"))
                .cornerRadius(10)
            }
            .padding(.bottom, 16)
        }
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