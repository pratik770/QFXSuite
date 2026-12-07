import SwiftUI

struct DashboardView: View {
    let initialDate: String
    let onSelectShow: (ShowRecord) -> Void

    @ObservedObject private var storage = QFXStorage.shared
    @State private var selectedDate: String
    @State private var selectedCity: String = "ALL"
    @State private var selectedMovie: String = "ALL"
    @State private var selectedStatus: String = "All Shows"
    @State private var searchText: String = ""
    @State private var sortMode: Int = 0
    @State private var selectedTab: Int = 0

    @State private var expandedMovie: String? = nil
    @State private var expandedCity: String? = nil
    @State private var expandedCinema: String? = nil
    @State private var collapsedShowGroups: Set<String> = []

    @State private var showCalendar = false
    @State private var showMoviePicker = false
    @State private var showCopyPicker = false
    @State private var showPortModal = false
    @State private var shareItems: [Any] = []
    @State private var showShareSheet = false
    @State private var copiedBanner = false
    @State private var isImporting = false
    @State private var busyMessage = "Importing QFX data..."
    @State private var importAlertMsg: String?

    @FocusState private var isSearchFocused: Bool

    init(initialDate: String, onSelectShow: @escaping (ShowRecord) -> Void) {
        self.initialDate = initialDate
        self.onSelectShow = onSelectShow
        _selectedDate = State(initialValue: initialDate)
    }

    var body: some View {
        ZStack {
            VStack(spacing: 10) {
                let shows = filteredShows()
                let totalGross = shows.reduce(0.0) { $0 + $1.gross_npr }
                let totalNet = shows.reduce(0.0) { $0 + $1.net_npr }
                let totalSold = shows.reduce(0) { $0 + $1.sold }
                let totalCap = shows.reduce(0) { $0 + $1.capacity }
                let totalBO = shows.reduce(0) { $0 + $1.boxoffice_sold }
                let totalONL = shows.reduce(0) { $0 + $1.online_sold }
                let occ = totalCap > 0 ? (Double(totalSold) / Double(totalCap)) * 100.0 : 0.0
                let startedCount = shows.filter { Self.checkShowStarted(dateStr: $0.date, timeStr: $0.show_time) }.count
                let leftCount = max(0, shows.count - startedCount)
                let channelsLine = aggregatedChannelsText(for: shows)

                VStack(alignment: .leading, spacing: 4) {
                    Text("Gross: NPR \(QFXHelpers.fmtNp(totalGross)) (Net: \(QFXHelpers.fmtNp(totalNet)))")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(Color(hex: "#22C55E"))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)

                    Text("\(QFXHelpers.fmtNp(totalSold))/\(QFXHelpers.fmtNp(totalCap)) (\(String(format: "%.1f", occ))%) • BO:\(QFXHelpers.fmtNp(totalBO)) | ONL:\(QFXHelpers.fmtNp(totalONL)) • \(QFXHelpers.fmtNp(shows.count)) shows (\(QFXHelpers.fmtNp(startedCount)) started, \(QFXHelpers.fmtNp(leftCount)) left)")
                        .font(.system(size: 11.5))
                        .foregroundColor(Color(hex: "#D1D5DB"))
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)

                    Text("Channels: \(channelsLine)")
                        .font(.system(size: 10.5))
                        .foregroundColor(Color(hex: "#60A5FA"))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(Color(hex: "#131926"))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color(hex: "#1F2937"), lineWidth: 1))
                .cornerRadius(12)

                HStack(spacing: 6) {
                    Button {
                        isSearchFocused = false
                        Task {
                            await storage.refreshCache()
                            showCalendar = true
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text("📅")
                                .font(.system(size: 11))
                            Text(selectedDate == "ALL" ? "All" : String(selectedDate.suffix(5)))
                                .font(.system(size: 11.5, weight: .bold))
                                .foregroundColor(.white)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 32)
                        .background(selectedDate != "ALL" ? Color(hex: "#2563EB") : Color(hex: "#161B26"))
                        .cornerRadius(8)
                    }

                    Menu {
                        Button("City: ALL") { selectedCity = "ALL" }
                        ForEach(distinctValues(for: \.city), id: \.self) { c in
                            Button(c) { selectedCity = c }
                        }
                    } label: {
                        DashboardChip(
                            title: selectedCity == "ALL" ? "City: ALL" : selectedCity,
                            bgHex: selectedCity != "ALL" ? "#2563EB" : "#161B26"
                        )
                    }

                    Button {
                        isSearchFocused = false
                        showMoviePicker = true
                    } label: {
                        DashboardChip(
                            title: selectedMovie == "ALL" ? "Movie: ALL" : selectedMovie,
                            bgHex: selectedMovie != "ALL" ? "#2563EB" : "#161B26"
                        )
                    }

                    Button {
                        switch selectedStatus {
                        case "All Shows":
                            selectedStatus = "Started"
                        case "Started":
                            selectedStatus = "Upcoming"
                        default:
                            selectedStatus = "All Shows"
                        }
                    } label: {
                        DashboardChip(
                            title: selectedStatus,
                            bgHex: statusChipColorHex()
                        )
                    }
                }

                HStack(spacing: 6) {
                    TextField("Filter cinema, movie, hall, channel, ss_id, or time...", text: $searchText)
                        .font(.system(size: 13))
                        .foregroundColor(.white)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .focused($isSearchFocused)

                    if !searchText.isEmpty {
                        Button {
                            searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 15))
                                .foregroundColor(Color(hex: "#9CA3AF"))
                        }
                    }
                }
                .padding(.horizontal, 12)
                .frame(height: 36)
                .background(Color(hex: "#161B26"))
                .cornerRadius(9)

                Picker("View Mode", selection: $selectedTab) {
                    Text("Movies").tag(0)
                    Text("Cities").tag(1)
                    Text("Cinemas").tag(2)
                    Text("Shows").tag(3)
                }
                .pickerStyle(.segmented)

                if shows.isEmpty {
                    Spacer()
                    VStack(spacing: 12) {
                        Text(selectedDate == "ALL" ? "No cached shows found." : "No cached shows found for \(selectedDate).")
                            .font(.system(size: 13))
                            .foregroundColor(Color(hex: "#9CA3AF"))

                        Button("📦 Port Historical Archive") {
                            showPortModal = true
                        }
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 16)
                        .frame(height: 40)
                        .background(Color(hex: "#059669"))
                        .cornerRadius(9)

                        Button("📄 Pick JSON/ZIP Files to Import") {
                            showCopyPicker = true
                        }
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 16)
                        .frame(height: 40)
                        .background(Color(hex: "#2563EB"))
                        .cornerRadius(9)
                    }
                    Spacer()
                } else {
                    switch selectedTab {
                    case 0:
                        groupedMoviesList(shows: shows)
                    case 1:
                        groupedCitiesList(shows: shows)
                    case 2:
                        groupedCinemasList(shows: shows)
                    default:
                        if sortMode == 4 || sortMode == 5 {
                            flatShowsBySSIDList(shows: shows)
                        } else {
                            groupedShowsByCinemaList(shows: shows)
                        }
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 6)

            if isImporting {
                Color.black.opacity(0.65).ignoresSafeArea()
                ProgressView(busyMessage)
                    .padding(22)
                    .background(Color(hex: "#131926"))
                    .cornerRadius(12)
            }
        }
        .background(Color(hex: "#0B0F17").ignoresSafeArea())
        .navigationTitle("Scraper2.0")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button(copiedBanner ? "Copied!" : "Copy") {
                    copySummary(shows: filteredShows())
                }
                .font(.system(size: 14, weight: .medium))

                Button("Reset") {
                    resetFilters()
                }
                .font(.system(size: 14, weight: .medium))

                Menu {
                    Section("Sort Order") {
                        Button(sortMode == 0 ? "✓ Default (Cinema / Time)" : "Default (Cinema / Time)") { sortMode = 0 }
                        Button(sortMode == 1 ? "✓ Gross (High → Low)" : "Gross (High → Low)") { sortMode = 1 }
                        Button(sortMode == 2 ? "✓ Occupancy % (High → Low)" : "Occupancy % (High → Low)") { sortMode = 2 }
                        Button(sortMode == 3 ? "✓ Tickets Sold (High → Low)" : "Tickets Sold (High → Low)") { sortMode = 3 }
                        Button(sortMode == 4 ? "✓ SSID Only (201, 202, 203…)" : "SSID Only (201, 202, 203…)") {
                            sortMode = 4
                            selectedTab = 3
                        }
                        Button(sortMode == 5 ? "✓ SSID Only (High → Low)" : "SSID Only (High → Low)") {
                            sortMode = 5
                            selectedTab = 3
                        }
                    }

                    Section("Data") {
                        Button {
                            showPortModal = true
                        } label: {
                            Label("Port Historical Archive", systemImage: "shippingbox")
                        }

                        Button {
                            isSearchFocused = false
                            busyMessage = "Rebuilding SQLite cache..."
                            isImporting = true
                            Task {
                                await storage.refreshCache(force: true)
                                isImporting = false
                                let totalShows = storage.totalIndexedShowCount > 0 ? storage.totalIndexedShowCount : storage.cachedShowsList.count
                                importAlertMsg = "Cache refreshed: \(QFXHelpers.fmtNp(totalShows)) total shows across \(QFXHelpers.fmtNp(storage.availableDates.count)) days indexed (\(QFXHelpers.fmtNp(storage.cachedShowsList.count)) recent shows active in RAM)."
                            }
                        } label: {
                            Label("Reload Cache", systemImage: "arrow.clockwise")
                        }

                        Button {
                            exportCSV(shows: filteredShows())
                        } label: {
                            Label("Export CSV", systemImage: "square.and.arrow.up")
                        }

                        Button {
                            showCopyPicker = true
                        } label: {
                            Label("Import JSON / ZIP", systemImage: "doc.badge.plus")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 16))
                }
            }

            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") {
                    isSearchFocused = false
                }
                .font(.system(size: 15, weight: .bold))
            }
        }
        .sheet(isPresented: $showPortModal) {
            PortArchiveModalView()
        }
        .sheet(isPresented: $showCalendar) {
            CalendarModalView(
                selectedDate: $selectedDate,
                cachedDates: storage.availableDates,
                allowAllOption: true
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
                        selectedDate = "ALL"
                        selectedCity = "ALL"
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showCopyPicker) {
            CopyDocumentPicker { urls in
                showCopyPicker = false
                guard !urls.isEmpty else { return }
                busyMessage = "Importing QFX data..."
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
        .alert("Scraper2.0", isPresented: Binding(
            get: { importAlertMsg != nil },
            set: { if !$0 { importAlertMsg = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(importAlertMsg ?? "")
        }
        .task {
            await storage.refreshCache()
            if selectedDate != "ALL",
               !storage.availableDates.contains(selectedDate),
               let latest = storage.availableDates.sorted(by: >).first {
                selectedDate = latest
            }
        }
    }

    // MARK: - Canonical Cinema Grouping Key
    private func cinemaGroupKey(for s: ShowRecord) -> String {
        let resolved = storage.canonicalCinema(
            cinemaId: s.cinema_id,
            rawCinema: s.cinema,
            rawCity: s.city
        )
        let cname = resolved.cinema.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let city = resolved.city.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !cname.isEmpty && cname != "unknown" {
            return "venue:\(cname)|\(city)"
        }
        if !resolved.cinemaId.isEmpty {
            return "cid:\(resolved.cinemaId)"
        }
        return "venue:unknown|\(city)"
    }

    private func cinemaDisplayTitle(for list: [ShowRecord]) -> String {
        guard let first = list.first else { return "Unknown" }
        let resolved = storage.canonicalCinema(
            cinemaId: first.cinema_id,
            rawCinema: first.cinema,
            rawCity: first.city
        )
        return "\(resolved.cinema) (\(resolved.city))"
    }

    @ViewBuilder
    private func groupedMoviesList(shows: [ShowRecord]) -> some View {
        let grouped = Dictionary(grouping: shows) { $0.movie.trimmingCharacters(in: .whitespacesAndNewlines) }
        let entries = buildGroupedStats(grouped: grouped, titleResolver: { key, _ in key })

        ScrollView {
            LazyVStack(spacing: 8) {
                ForEach(Array(entries.enumerated()), id: \.element.key) { idx, item in
                    let isExp = expandedMovie == item.key
                    VStack(alignment: .leading, spacing: 6) {
                        Button {
                            expandedMovie = isExp ? nil : item.key
                        } label: {
                            rankedGroupCardLabel(rank: idx + 1, item: item)
                        }

                        if isExp {
                            let subShows = sortShowRecords(grouped[item.key] ?? [])
                            ForEach(subShows) { s in
                                showDetailRow(s, includeCinema: false)
                            }
                        }
                    }
                    .padding(12)
                    .background(Color(hex: "#161B26"))
                    .cornerRadius(10)
                }
            }
            .padding(.bottom, 14)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    @ViewBuilder
    private func groupedCitiesList(shows: [ShowRecord]) -> some View {
        let grouped = Dictionary(grouping: shows) { $0.city.trimmingCharacters(in: .whitespacesAndNewlines) }
        let entries = buildGroupedStats(grouped: grouped, titleResolver: { key, _ in key })

        ScrollView {
            LazyVStack(spacing: 8) {
                ForEach(Array(entries.enumerated()), id: \.element.key) { idx, item in
                    let isExp = expandedCity == item.key
                    VStack(alignment: .leading, spacing: 6) {
                        Button {
                            expandedCity = isExp ? nil : item.key
                        } label: {
                            rankedGroupCardLabel(rank: idx + 1, item: item)
                        }

                        if isExp {
                            let subShows = sortShowRecords(grouped[item.key] ?? [])
                            ForEach(subShows) { s in
                                showDetailRow(s, includeCinema: true)
                            }
                        }
                    }
                    .padding(12)
                    .background(Color(hex: "#161B26"))
                    .cornerRadius(10)
                }
            }
            .padding(.bottom, 14)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    @ViewBuilder
    private func groupedCinemasList(shows: [ShowRecord]) -> some View {
        let grouped = Dictionary(grouping: shows) { cinemaGroupKey(for: $0) }
        let entries = buildGroupedStats(grouped: grouped) { _, list in
            cinemaDisplayTitle(for: list)
        }

        ScrollView {
            LazyVStack(spacing: 8) {
                ForEach(Array(entries.enumerated()), id: \.element.key) { idx, item in
                    let isExp = expandedCinema == item.key
                    VStack(alignment: .leading, spacing: 6) {
                        Button {
                            expandedCinema = isExp ? nil : item.key
                        } label: {
                            rankedGroupCardLabel(rank: idx + 1, item: item)
                        }

                        if isExp {
                            let subShows = sortShowRecords(grouped[item.key] ?? [])
                            ForEach(subShows) { s in
                                showDetailRow(s, includeCinema: false)
                            }
                        }
                    }
                    .padding(12)
                    .background(Color(hex: "#161B26"))
                    .cornerRadius(10)
                }
            }
            .padding(.bottom, 14)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    @ViewBuilder
    private func rankedGroupCardLabel(rank: Int, item: GroupedDashboardEntry) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("#\(rank) \(item.displayTitle)")
                .font(.system(size: 14.5, weight: .bold))
                .foregroundColor(.white)
                .multilineTextAlignment(.leading)

            Text("NPR \(QFXHelpers.fmtNp(item.gross)) | \(QFXHelpers.fmtNp(item.sold))/\(QFXHelpers.fmtNp(item.cap)) (\(String(format: "%.1f", item.occ))%) | BO:\(QFXHelpers.fmtNp(item.bo)) ONL:\(QFXHelpers.fmtNp(item.onl)) (\(item.onlPct)%)")
                .font(.system(size: 11.5))
                .foregroundColor(Color(hex: "#D1D5DB"))
                .multilineTextAlignment(.leading)

            Text("\(item.shows) shows")
                .font(.system(size: 11))
                .foregroundColor(Color(hex: "#9CA3AF"))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func flatShowsBySSIDList(shows: [ShowRecord]) -> some View {
        let sortedList = sortShowRecords(shows)

        ScrollView {
            LazyVStack(spacing: 6) {
                HStack {
                    Text(sortMode == 4 ? "Sorted by SSID Only (Low → High)" : "Sorted by SSID Only (High → Low)")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundColor(Color(hex: "#60A5FA"))
                    Spacer()
                    Text("\(QFXHelpers.fmtNp(sortedList.count)) shows")
                        .font(.system(size: 11))
                        .foregroundColor(Color(hex: "#9CA3AF"))
                }
                .padding(.vertical, 5)
                .padding(.horizontal, 10)
                .background(Color(hex: "#131926"))
                .cornerRadius(8)

                ForEach(sortedList) { s in
                    showDetailRow(s, includeCinema: true)
                }
            }
            .padding(.bottom, 14)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    @ViewBuilder
    private func groupedShowsByCinemaList(shows: [ShowRecord]) -> some View {
        let grouped = Dictionary(grouping: shows) { cinemaGroupKey(for: $0) }
        let sortedCinemaKeys = grouped.keys.sorted { a, b in
            let listA = grouped[a] ?? []
            let listB = grouped[b] ?? []
            if sortMode == 1 {
                let ga = listA.reduce(0.0) { $0 + $1.gross_npr }
                let gb = listB.reduce(0.0) { $0 + $1.gross_npr }
                return ga > gb
            }
            return cinemaDisplayTitle(for: listA) < cinemaDisplayTitle(for: listB)
        }

        ScrollView {
            LazyVStack(spacing: 10) {
                ForEach(sortedCinemaKeys, id: \.self) { groupKey in
                    let list = sortShowRecords(grouped[groupKey] ?? [])
                    let cinemaHeader = cinemaDisplayTitle(for: list)
                    let cGross = list.reduce(0.0) { $0 + $1.gross_npr }
                    let cSold = list.reduce(0) { $0 + $1.sold }
                    let cCap = list.reduce(0) { $0 + $1.capacity }
                    let cOccInt = cCap > 0 ? Int((Double(cSold) / Double(cCap) * 100.0).rounded()) : 0
                    let isCollapsed = collapsedShowGroups.contains(groupKey)

                    VStack(alignment: .leading, spacing: 6) {
                        Button {
                            if isCollapsed {
                                collapsedShowGroups.remove(groupKey)
                            } else {
                                collapsedShowGroups.insert(groupKey)
                            }
                        } label: {
                            HStack {
                                Text("\(cinemaHeader) • \(QFXHelpers.fmtNp(cSold))/\(QFXHelpers.fmtNp(cCap)) (\(cOccInt)%) • NPR \(QFXHelpers.fmtNp(cGross))")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundColor(Color(hex: "#60A5FA"))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)
                                Spacer()
                            }
                            .padding(.vertical, 6)
                            .padding(.horizontal, 10)
                            .background(Color(hex: "#131926"))
                            .cornerRadius(8)
                        }

                        if !isCollapsed {
                            ForEach(list) { s in
                                showDetailRow(s, includeCinema: false)
                            }
                        }
                    }
                }
            }
            .padding(.bottom, 14)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    @ViewBuilder
    private func showDetailRow(_ s: ShowRecord, includeCinema: Bool) -> some View {
        let started = Self.checkShowStarted(dateStr: s.date, timeStr: s.show_time)
        Button {
            isSearchFocused = false
            onSelectShow(s)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                if includeCinema {
                    Text("ID:\(s.ss_id) • \(s.cinema) (\(s.city)) — \(s.movie)\(s.has_seat_snapshot ? " [SNAP]" : "")")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundColor(.white)
                        .multilineTextAlignment(.leading)

                    Text("\(started ? "[STARTED]" : "[UPCOMING]") \(s.date) • \(s.hall) • \(s.show_time) • \(QFXHelpers.fmtNp(s.sold))/\(QFXHelpers.fmtNp(s.capacity)) (\(String(format: "%.1f", s.occupancy_pct))%) • BO:\(s.boxoffice_sold) ONL:\(s.online_sold) | NPR \(QFXHelpers.fmtNp(s.gross_npr))")
                        .font(.system(size: 11))
                        .foregroundColor(Color(hex: "#9CA3AF"))
                        .multilineTextAlignment(.leading)
                } else {
                    Text("\(s.date) • \(s.hall) • \(s.show_time) — \(s.movie)\(s.has_seat_snapshot ? " [SNAP]" : "")")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundColor(.white)
                        .multilineTextAlignment(.leading)

                    Text("\(started ? "[STARTED]" : "[UPCOMING]") ID:\(s.ss_id) • \(QFXHelpers.fmtNp(s.sold))/\(QFXHelpers.fmtNp(s.capacity)) (\(String(format: "%.1f", s.occupancy_pct))%) • BO:\(s.boxoffice_sold) ONL:\(s.online_sold) | NPR \(QFXHelpers.fmtNp(s.gross_npr))")
                        .font(.system(size: 11))
                        .foregroundColor(Color(hex: "#9CA3AF"))
                        .multilineTextAlignment(.leading)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(Color(hex: "#161B26"))
            .cornerRadius(9)
        }
    }

    private struct GroupedDashboardEntry {
        let key: String
        let displayTitle: String
        let gross: Double
        let sold: Int
        let cap: Int
        let bo: Int
        let onl: Int
        let shows: Int
        let occ: Double

        var onlPct: Int {
            let tot = bo + onl
            return tot > 0 ? Int((Double(onl) / Double(tot) * 100.0).rounded()) : 0
        }
    }

    private func buildGroupedStats(
        grouped: [String: [ShowRecord]],
        titleResolver: (String, [ShowRecord]) -> String
    ) -> [GroupedDashboardEntry] {
        grouped.map { key, list in
            let gross = list.reduce(0.0) { $0 + $1.gross_npr }
            let sold = list.reduce(0) { $0 + $1.sold }
            let cap = list.reduce(0) { $0 + $1.capacity }
            let bo = list.reduce(0) { $0 + $1.boxoffice_sold }
            let onl = list.reduce(0) { $0 + $1.online_sold }
            let occ = cap > 0 ? (Double(sold) / Double(cap)) * 100.0 : 0.0
            let title = titleResolver(key, list)
            return GroupedDashboardEntry(
                key: key.isEmpty ? "Unknown" : key,
                displayTitle: title.isEmpty ? "Unknown" : title,
                gross: gross,
                sold: sold,
                cap: cap,
                bo: bo,
                onl: onl,
                shows: list.count,
                occ: occ
            )
        }.sorted { a, b in
            switch sortMode {
            case 2: return a.occ > b.occ
            case 3: return a.sold > b.sold
            default: return a.gross > b.gross
            }
        }
    }

    private func statusChipColorHex() -> String {
        switch selectedStatus {
        case "Started": return "#059669"
        case "Upcoming": return "#EA580C"
        default: return "#161B26"
        }
    }

    private func aggregatedChannelsText(for shows: [ShowRecord]) -> String {
        var counts: [String: Int] = [:]
        for s in shows {
            for (k, v) in s.channel_counts {
                counts[k, default: 0] += v
            }
        }
        if counts.isEmpty { return "None" }
        return counts.sorted { $0.value > $1.value }
            .map { "\($0.key):\(QFXHelpers.fmtNp($0.value))" }
            .joined(separator: ", ")
    }

    private func resetFilters() {
        selectedDate = "ALL"
        selectedCity = "ALL"
        selectedMovie = "ALL"
        selectedStatus = "All Shows"
        searchText = ""
        sortMode = 0
        expandedMovie = nil
        expandedCity = nil
        expandedCinema = nil
        collapsedShowGroups.removeAll()
        isSearchFocused = false
    }

    static func checkShowStarted(dateStr: String, timeStr: String) -> Bool {
        let today = QFXHelpers.todayString()
        if dateStr < today { return true }
        if dateStr > today { return false }
        let cal = Calendar.current
        let now = Date()
        let nowMins = cal.component(.hour, from: now) * 60 + cal.component(.minute, from: now)
        return nowMins >= QFXHelpers.parseTimeMinutes(timeStr)
    }

    private func baseDateShows() -> [ShowRecord] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if selectedDate == "ALL" {
            if storage.totalIndexedShowCount > storage.cachedShowsList.count &&
               (!q.isEmpty || selectedCity != "ALL" || selectedMovie != "ALL") {
                return storage.searchShowsOnDemand(query: q, city: selectedCity, movie: selectedMovie, limit: 3000)
            }
            return storage.cachedShowsList
        }
        return storage.showsForDateOnDemand(selectedDate)
    }

    private func moviePickerScopedShows() -> [ShowRecord] {
        baseDateShows().filter { s in
            if selectedCity != "ALL" && s.city != selectedCity { return false }
            return true
        }
    }

    private func distinctValues(for kp: KeyPath<ShowRecord, String>) -> [String] {
        Array(Set(baseDateShows().map { $0[keyPath: kp] }.filter { !$0.isEmpty })).sorted()
    }

    private func filteredShows() -> [ShowRecord] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered = baseDateShows().filter { s in
            if selectedCity != "ALL" && s.city != selectedCity { return false }
            if selectedMovie != "ALL" && s.movie != selectedMovie { return false }
            if selectedStatus == "Started" && !Self.checkShowStarted(dateStr: s.date, timeStr: s.show_time) { return false }
            if selectedStatus == "Upcoming" && Self.checkShowStarted(dateStr: s.date, timeStr: s.show_time) { return false }
            if !q.isEmpty {
                let channelsStr = s.channel_counts.keys.joined(separator: " ")
                let hay = "\(s.movie) \(s.cinema) \(s.hall) \(s.city) \(s.ss_id) \(s.cinema_id) \(s.show_time) \(channelsStr)".lowercased()
                if !hay.contains(q) { return false }
            }
            return true
        }
        return sortShowRecords(filtered)
    }

    private func sortShowRecords(_ list: [ShowRecord]) -> [ShowRecord] {
        list.sorted { a, b in
            switch sortMode {
            case 1: return a.gross_npr > b.gross_npr
            case 2: return a.occupancy_pct > b.occupancy_pct
            case 3: return a.sold > b.sold
            case 4:
                let ia = Int(a.ss_id.trimmingCharacters(in: .whitespacesAndNewlines))
                let ib = Int(b.ss_id.trimmingCharacters(in: .whitespacesAndNewlines))
                if let ia, let ib, ia != ib { return ia < ib }
                return a.ss_id.localizedStandardCompare(b.ss_id) == .orderedAscending
            case 5:
                let ia = Int(a.ss_id.trimmingCharacters(in: .whitespacesAndNewlines))
                let ib = Int(b.ss_id.trimmingCharacters(in: .whitespacesAndNewlines))
                if let ia, let ib, ia != ib { return ia > ib }
                return a.ss_id.localizedStandardCompare(b.ss_id) == .orderedDescending
            default:
                if a.date != b.date { return a.date > b.date }
                if a.cinema != b.cinema { return a.cinema < b.cinema }
                let ha = QFXHelpers.hallSortKey(a.hall), hb = QFXHelpers.hallSortKey(b.hall)
                if ha != hb { return ha < hb }
                return QFXHelpers.parseTimeMinutes(a.show_time) < QFXHelpers.parseTimeMinutes(b.show_time)
            }
        }
    }

    private func copySummary(shows: [ShowRecord]) {
        let totalGross = shows.reduce(0.0) { $0 + $1.gross_npr }
        let totalSold = shows.reduce(0) { $0 + $1.sold }
        let totalCap = shows.reduce(0) { $0 + $1.capacity }
        let occ = totalCap > 0 ? Double(totalSold) / Double(totalCap) * 100.0 : 0.0
        var lines = [
            "🎬 Scraper2.0 (\(selectedDate))",
            "Shows: \(shows.count) | Sold: \(QFXHelpers.fmtNp(totalSold))/\(QFXHelpers.fmtNp(totalCap)) (\(String(format: "%.1f", occ))%)",
            "Gross: NPR \(QFXHelpers.fmtNp(totalGross))",
            ""
        ]
        for s in shows {
            lines.append("• ID:\(s.ss_id) | \(s.cinema) | \(s.hall) | \(s.show_time) | \(s.movie): \(s.sold)/\(s.capacity) (NPR \(QFXHelpers.fmtNp(s.gross_npr)))")
        }
        UIPasteboard.general.string = lines.joined(separator: "\n")
        copiedBanner = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            copiedBanner = false
        }
    }

    private func exportCSV(shows: [ShowRecord]) {
        var rows = ["date,city,cinema_id,cinema,hall,movie,show_time,ss_id,sold,capacity,occupancy_pct,gross_npr,net_npr,bo_sold,onl_sold"]
        for s in shows {
            let safeMovie = "\"\(s.movie.replacingOccurrences(of: "\"", with: "\"\""))\""
            rows.append("\(s.date),\(s.city),\(s.cinema_id),\(s.cinema),\(s.hall),\(safeMovie),\(s.show_time),\(s.ss_id),\(s.sold),\(s.capacity),\(String(format: "%.1f", s.occupancy_pct)),\(Int(s.gross_npr)),\(Int(s.net_npr)),\(s.boxoffice_sold),\(s.online_sold)")
        }
        let csvURL = FileManager.default.temporaryDirectory.appendingPathComponent("scraper2_dashboard_\(selectedDate).csv")
        try? rows.joined(separator: "\n").data(using: .utf8)?.write(to: csvURL)
        shareItems = [csvURL]
        showShareSheet = true
    }
}

struct DashboardChip: View {
    let title: String
    let bgHex: String

    var body: some View {
        Text(title)
            .font(.system(size: 11.5, weight: .bold))
            .foregroundColor(.white)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity)
            .frame(height: 32)
            .background(Color(hex: bgHex))
            .cornerRadius(8)
    }
}