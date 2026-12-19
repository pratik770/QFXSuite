import SwiftUI

struct SeatMapView: View {
    let show: ShowRecord

    @StateObject private var webSession = QFXWebSession()
    private let storage = QFXStorage.shared

    @State private var currentShow: ShowRecord
    @State private var seats: [SeatItem] = []
    @State private var isLoadingLive = false
    @State private var isLiveSynced = false
    @State private var statusTitle = "CACHED SNAPSHOT"
    @State private var statusTimestamp = ""
    @State private var selectedTierFilter: String = "ALL"
    @State private var selectedChannelFilter: String = "ALL"
    @State private var inspectedSeat: SeatItem? = nil

    init(show: ShowRecord) {
        self.show = show
        _currentShow = State(initialValue: show)
    }

    private var availableTiers: [String] {
        let set = Set(seats.map(\.tier).filter { !$0.isEmpty })
        return ["ALL"] + set.sorted()
    }

    private struct GridRowModel: Identifiable {
        var id: String { "\(rowIndex)_\(rowLabel)" }
        let rowIndex: Int
        let rowLabel: String
        let isWalkwayGap: Bool
        let slots: [SeatItem?]
    }

    private var auditoriumGrid: (hasExplicitCoords: Bool, rows: [GridRowModel]) {
        let validCoordSeats = seats.filter { $0.row != nil && $0.col != nil }

        guard validCoordSeats.count >= max(1, seats.count / 2) else {
            let grouped = Dictionary(grouping: seats) { $0.row ?? 0 }
            let rows = grouped.keys.sorted().map { rNum -> GridRowModel in
                let rowItems = (grouped[rNum] ?? []).sorted { a, b in
                    let ca = a.col ?? QFXHelpers.naturalSeatNumber(a.seat)
                    let cb = b.col ?? QFXHelpers.naturalSeatNumber(b.seat)
                    if ca != cb { return ca < cb }
                    return a.seat < b.seat
                }
                let label = rowItems.first.map { QFXHelpers.extractRowLetter($0.seat) } ?? String(rNum)
                return GridRowModel(
                    rowIndex: rNum,
                    rowLabel: label.isEmpty ? String(rNum) : label,
                    isWalkwayGap: false,
                    slots: rowItems.map { Optional($0) }
                )
            }
            return (false, rows)
        }

        let allRows = validCoordSeats.compactMap(\.row)
        let allCols = validCoordSeats.compactMap(\.col)
        guard let minRow = allRows.min(),
              let maxRow = allRows.max(),
              let minCol = allCols.min(),
              let maxCol = allCols.max() else {
            return (false, [])
        }

        let rowSpan = maxRow - minRow + 1
        let colSpan = maxCol - minCol + 1
        let colRange: [Int] = colSpan <= 80
            ? Array(minCol...maxCol)
            : Array(Set(allCols)).sorted()

        var lookup: [Int: [Int: SeatItem]] = [:]
        var overflowByRow: [Int: [SeatItem]] = [:]

        for seat in seats {
            if let r = seat.row, let c = seat.col {
                if lookup[r]?[c] == nil {
                    lookup[r, default: [:]][c] = seat
                } else {
                    overflowByRow[r, default: []].append(seat)
                }
            } else {
                overflowByRow[minRow, default: []].append(seat)
            }
        }

        let rowRange: [Int] = rowSpan <= 60
            ? Array(minRow...maxRow)
            : Array(Set(allRows)).sorted()

        var builtRows: [GridRowModel] = []
        for r in rowRange {
            let rowDict = lookup[r] ?? [:]
            let extras = (overflowByRow[r] ?? []).sorted {
                QFXHelpers.naturalSeatNumber($0.seat) < QFXHelpers.naturalSeatNumber($1.seat)
            }

            if rowDict.isEmpty && extras.isEmpty {
                builtRows.append(GridRowModel(
                    rowIndex: r,
                    rowLabel: "",
                    isWalkwayGap: true,
                    slots: []
                ))
                continue
            }

            var slots: [SeatItem?] = colRange.map { c in rowDict[c] }
            if !extras.isEmpty {
                slots.append(contentsOf: extras.map { Optional($0) })
            }

            let firstSeat = slots.compactMap { $0 }.first
            let extracted = firstSeat.map { QFXHelpers.extractRowLetter($0.seat) } ?? ""
            let label = extracted.isEmpty ? String(r) : extracted

            builtRows.append(GridRowModel(
                rowIndex: r,
                rowLabel: label,
                isWalkwayGap: false,
                slots: slots
            ))
        }

        return (true, builtRows)
    }

    var body: some View {
        let grid = auditoriumGrid
        let holdCount = seats.filter { !$0.sold && $0.hold }.count

        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(currentShow.movie)
                            .font(.system(size: 16, weight: .bold))
                            .foregroundColor(.white)
                            .lineLimit(2)

                        Text("\(currentShow.cinema) • \(currentShow.hall) • \(currentShow.date) \(currentShow.show_time)")
                            .font(.system(size: 11.5))
                            .foregroundColor(Color(hex: "#9CA3AF"))
                    }
                    Spacer()
                    if isLoadingLive {
                        ProgressView()
                            .tint(Color(hex: "#60A5FA"))
                            .scaleEffect(0.85)
                    }
                }

                // Two-line status badge so cached/live tags and timestamps never truncate
                VStack(alignment: .leading, spacing: 2) {
                    Text(statusTitle)
                        .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                        .foregroundColor(isLiveSynced ? Color(hex: "#34D399") : Color(hex: "#FBBF24"))
                        .lineLimit(1)

                    if !statusTimestamp.isEmpty {
                        Text(statusTimestamp)
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundColor(isLiveSynced ? Color(hex: "#A7F3D0") : Color(hex: "#FDE68A"))
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(isLiveSynced ? Color(hex: "#064E3B") : Color(hex: "#292014"))
                .cornerRadius(6)

                HStack(spacing: 8) {
                    Text("ID:\(currentShow.ss_id)")
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(Color(hex: "#93C5FD"))

                    if !currentShow.seat_layout_id.isEmpty {
                        Text("Layout:\(currentShow.seat_layout_id)")
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .foregroundColor(Color(hex: "#A78BFA"))
                    }

                    Spacer()

                    Text("\(QFXHelpers.fmtNp(currentShow.sold))/\(QFXHelpers.fmtNp(currentShow.capacity)) (\(String(format: "%.1f", currentShow.occupancy_pct))%)")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundColor(.white)
                }

                HStack(spacing: 10) {
                    Text("Gross: NPR \(QFXHelpers.fmtNp(currentShow.gross_npr))")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(Color(hex: "#34D399"))

                    Text("BO: \(QFXHelpers.fmtNp(currentShow.boxoffice_sold)) • ONL: \(QFXHelpers.fmtNp(currentShow.online_sold))\(holdCount > 0 ? " • Hold: \(holdCount)" : "")")
                        .font(.system(size: 11))
                        .foregroundColor(Color(hex: "#D1D5DB"))

                    Spacer()
                }

                if !currentShow.channel_breakdown.isEmpty {
                    Text("Channels: \(currentShow.channel_breakdown)")
                        .font(.system(size: 10.5))
                        .foregroundColor(Color(hex: "#9CA3AF"))
                        .lineLimit(2)
                }
            }
            .padding(12)
            .background(Color(hex: "#131926"))

            VStack(spacing: 6) {
                HStack(spacing: 10) {
                    legendDot(color: Color(hex: "#1F2937"), label: "Open")
                    legendDot(color: Color(hex: "#EF4444"), label: "BoxOffice")
                    legendDot(color: Color(hex: "#2563EB"), label: "Online")
                    legendDot(color: Color(hex: "#F59E0B"), label: "Hold")
                    Spacer()
                    Text("Tap seat for details")
                        .font(.system(size: 9.5))
                        .foregroundColor(Color(hex: "#9CA3AF"))
                }
                .font(.system(size: 10.5, weight: .semibold))

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(["ALL", "BOXOFFICE", "ONLINE", "HOLD", "AVAILABLE"], id: \.self) { ch in
                            Button {
                                selectedChannelFilter = ch
                            } label: {
                                Text(ch == "ALL" ? "All Status" : ch.capitalized)
                                    .font(.system(size: 10.5, weight: .bold))
                                    .foregroundColor(selectedChannelFilter == ch ? .white : Color(hex: "#9CA3AF"))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(selectedChannelFilter == ch ? Color(hex: "#2563EB") : Color(hex: "#1F2937"))
                                    .cornerRadius(6)
                            }
                        }

                        if availableTiers.count > 2 {
                            ForEach(availableTiers.filter { $0 != "ALL" }, id: \.self) { tier in
                                Button {
                                    selectedTierFilter = (selectedTierFilter == tier) ? "ALL" : tier
                                } label: {
                                    Text(tier)
                                        .font(.system(size: 10.5, weight: .bold))
                                        .foregroundColor(selectedTierFilter == tier ? .white : Color(hex: "#9CA3AF"))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(selectedTierFilter == tier ? Color(hex: "#059669") : Color(hex: "#1F2937"))
                                        .cornerRadius(6)
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color(hex: "#0F172A"))

            if let seat = inspectedSeat {
                seatInspectorBanner(seat)
            }

            VStack(spacing: 3) {
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color(hex: "#60A5FA").opacity(0.65))
                    .frame(height: 4)
                    .padding(.horizontal, 40)
                Text("SCREEN THIS WAY")
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .foregroundColor(Color(hex: "#93C5FD"))
            }
            .padding(.vertical, 8)

            if seats.isEmpty {
                Spacer()
                VStack(spacing: 8) {
                    Text(isLoadingLive ? "Fetching live seat layout..." : "No cached or live seat records available for this show.")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(Color(hex: "#9CA3AF"))
                        .multilineTextAlignment(.center)
                    if !isLoadingLive {
                        Button("Force Live Fetch") {
                            Task { await refreshLiveAndPersist(force: true) }
                        }
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(Color(hex: "#2563EB"))
                        .cornerRadius(8)
                    }
                }
                .padding(24)
                Spacer()
            } else {
                ScrollView([.horizontal, .vertical]) {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(grid.rows) { group in
                            if group.isWalkwayGap {
                                Color.clear
                                    .frame(height: 12)
                            } else {
                                HStack(spacing: 4) {
                                    Text(group.rowLabel)
                                        .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                        .foregroundColor(Color(hex: "#9CA3AF"))
                                        .frame(width: 24, alignment: .trailing)

                                    ForEach(Array(group.slots.enumerated()), id: \.offset) { _, seatOpt in
                                        if let seat = seatOpt {
                                            seatCell(seat)
                                        } else {
                                            Color.clear
                                                .frame(width: 28, height: 24)
                                        }
                                    }

                                    Text(group.rowLabel)
                                        .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                        .foregroundColor(Color(hex: "#9CA3AF"))
                                        .frame(width: 24, alignment: .leading)
                                }
                            }
                        }
                    }
                    .padding(14)
                }
            }
        }
        .background(Color(hex: "#0B0F17").ignoresSafeArea())
        .navigationTitle("Seat Map")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await refreshLiveAndPersist(force: true) }
                } label: {
                    if isLoadingLive {
                        ProgressView()
                            .tint(.white)
                            .scaleEffect(0.8)
                    } else {
                        Text("Force Live")
                            .font(.system(size: 13, weight: .bold))
                    }
                }
                .disabled(isLoadingLive)
            }
        }
        .task {
            loadCachedSnapshotFirst()
            await refreshLiveAndPersist(force: false)
        }
    }

    @ViewBuilder
    private func seatInspectorBanner(_ seat: SeatItem) -> some View {
        let stateLabel: String = {
            if seat.sold { return "SOLD (\(seat.group))" }
            if seat.hold { return "HOLD / RESERVED" }
            return "OPEN / AVAILABLE"
        }()

        let badgeColor: Color = {
            if seat.sold {
                return seat.group == "BOXOFFICE" ? Color(hex: "#EF4444") : Color(hex: "#2563EB")
            }
            if seat.hold { return Color(hex: "#F59E0B") }
            return Color(hex: "#059669")
        }()

        let channelDetail: String = {
            let ch = seat.channel.trimmingCharacters(in: .whitespacesAndNewlines)
            let cid = (seat.channel_id ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !ch.isEmpty && !cid.isEmpty { return "\(ch) (ID: \(cid))" }
            if !ch.isEmpty { return ch }
            if !cid.isEmpty { return "Channel ID: \(cid)" }
            return seat.sold ? "Unknown Channel" : "—"
        }()

        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text("Seat \(seat.seat)")
                        .font(.system(size: 13, weight: .bold, design: .monospaced))
                        .foregroundColor(.white)

                    Text(seat.tier)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(Color(hex: "#93C5FD"))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color(hex: "#1E293B"))
                        .cornerRadius(4)

                    Text(stateLabel)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(badgeColor)
                        .cornerRadius(4)
                }

                Text("Price: NPR \(QFXHelpers.fmtNp(seat.price)) (Net: \(QFXHelpers.fmtNp(seat.net))) • Channel: \(channelDetail) • Status: \(seat.status)")
                    .font(.system(size: 10.5))
                    .foregroundColor(Color(hex: "#D1D5DB"))
                    .lineLimit(2)
            }

            Spacer()

            Button {
                inspectedSeat = nil
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 18))
                    .foregroundColor(Color(hex: "#9CA3AF"))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(hex: "#162033"))
        .overlay(
            Rectangle()
                .frame(height: 1)
                .foregroundColor(Color(hex: "#2563EB")),
            alignment: .bottom
        )
    }

    private func legendDot(color: Color, label: String) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 3)
                .fill(color)
                .frame(width: 11, height: 11)
            Text(label)
                .foregroundColor(Color(hex: "#D1D5DB"))
        }
    }

    @ViewBuilder
    private func seatCell(_ seat: SeatItem) -> some View {
        let matchesTier = selectedTierFilter == "ALL" || seat.tier == selectedTierFilter
        let matchesChannel: Bool = {
            switch selectedChannelFilter {
            case "BOXOFFICE": return seat.sold && seat.group == "BOXOFFICE"
            case "ONLINE": return seat.sold && seat.group == "ONLINE"
            case "HOLD": return !seat.sold && seat.hold
            case "AVAILABLE": return !seat.sold && !seat.hold
            default: return true
            }
        }()
        let isDimmed = !(matchesTier && matchesChannel)
        let isInspected = inspectedSeat?.seat == seat.seat

        let bgColor: Color = {
            if seat.sold {
                return seat.group == "BOXOFFICE" ? Color(hex: "#EF4444") : Color(hex: "#2563EB")
            } else if seat.hold {
                return Color(hex: "#F59E0B")
            } else {
                return Color(hex: "#1F2937")
            }
        }()

        Button {
            inspectedSeat = (inspectedSeat?.seat == seat.seat) ? nil : seat
        } label: {
            Text(seat.seat)
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundColor(.white)
                .frame(width: 28, height: 24)
                .background(bgColor)
                .cornerRadius(4)
                .overlay(
                    RoundedRectangle(cornerRadius: 4)
                        .stroke(isInspected ? Color.white : Color.clear, lineWidth: 2)
                )
                .opacity(isDimmed ? 0.22 : 1.0)
        }
        .buttonStyle(.plain)
    }

    private func parseShowStartDate(dateStr: String, timeStr: String) -> Date? {
        let dParts = dateStr.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "-")
        guard dParts.count == 3,
              let year = Int(dParts[0]),
              let month = Int(dParts[1]),
              let day = Int(dParts[2]) else { return nil }

        let totalMinutes = QFXHelpers.parseTimeMinutes(timeStr)
        guard totalMinutes >= 0 && totalMinutes < 24 * 60 else { return nil }

        var comps = DateComponents()
        comps.year = year
        comps.month = month
        comps.day = day
        comps.hour = totalMinutes / 60
        comps.minute = totalMinutes % 60
        comps.second = 0
        return Calendar.current.date(from: comps)
    }

    private func parseCachedTimestamp(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let isoFrac = ISO8601DateFormatter()
        isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = isoFrac.date(from: trimmed) { return d }

        let isoBasic = ISO8601DateFormatter()
        isoBasic.formatOptions = [.withInternetDateTime]
        if let d = isoBasic.date(from: trimmed) { return d }

        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        for fmt in ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm"] {
            df.dateFormat = fmt
            if let d = df.date(from: trimmed) { return d }
        }
        return nil
    }

    private func formattedSavedTimestamp() -> String? {
        guard let cachedAt = parseCachedTimestamp(currentShow.snapshot_saved_at) else { return nil }
        let df = DateFormatter()
        df.locale = Locale.current
        if Calendar.current.isDateInToday(cachedAt) {
            df.dateFormat = "yyyy-MM-dd h:mm:ss a
"
        } else {
            df.dateFormat = "yyyy-MM-dd h:mm:ss a"
        }
        return df.string(from: cachedAt)
    }

    private func setCachedStatus(suffix: String? = nil) {
        statusTitle = (suffix == "FINAL • +3H") ? "CACHED SNAPSHOT • FINAL (+3H)" : "CACHED SNAPSHOT"
        let ts = formattedSavedTimestamp()
        if let suffix = suffix, suffix != "FINAL • +3H", let ts = ts {
            statusTimestamp = "\(suffix) • \(ts)"
        } else if let suffix = suffix, suffix != "FINAL • +3H" {
            statusTimestamp = suffix
        } else if let ts = ts {
            statusTimestamp = "Saved \(ts)"
        } else {
            statusTimestamp = ""
        }
    }

    private func shouldSkipAutomaticLiveFetch() -> Bool {
        guard !seats.isEmpty,
              let showStart = parseShowStartDate(dateStr: currentShow.date, timeStr: currentShow.show_time),
              let cachedAt = parseCachedTimestamp(currentShow.snapshot_saved_at) else {
            return false
        }
        let cutoff = showStart.addingTimeInterval(3 * 3600)
        return cachedAt >= cutoff
    }

    private func loadCachedSnapshotFirst() {
        if let transient = show.transient_snapshot, !transient.isEmpty {
            seats = transient
            setCachedStatus(suffix: shouldSkipAutomaticLiveFetch() ? "FINAL • +3H" : nil)
            return
        }
        if let loaded = storage.loadSeatLayoutSnapshot(for: show) {
            let savedFile = loaded.file
            seats = loaded.seats
            if !savedFile.cinema_id.isEmpty { currentShow.cinema_id = savedFile.cinema_id }
            if !savedFile.screen_id.isEmpty { currentShow.screen_id = savedFile.screen_id }
            if !savedFile.seat_layout_id.isEmpty { currentShow.seat_layout_id = savedFile.seat_layout_id }
            currentShow.capacity = max(currentShow.capacity, savedFile.capacity)
            currentShow.sold = max(currentShow.sold, savedFile.sold)
            currentShow.boxoffice_sold = max(currentShow.boxoffice_sold, savedFile.boxoffice_sold)
            currentShow.online_sold = max(currentShow.online_sold, savedFile.online_sold)
            currentShow.gross_npr = max(currentShow.gross_npr, savedFile.gross_npr)
            currentShow.net_npr = max(currentShow.net_npr, savedFile.net_npr)
            if !savedFile.channel_counts.isEmpty {
                currentShow.channel_counts = savedFile.channel_counts
                currentShow.channel_breakdown = savedFile.channel_breakdown
            }
            currentShow.has_seat_snapshot = true
            currentShow.snapshot_saved_at = savedFile.snapshot_saved_at
            setCachedStatus(suffix: shouldSkipAutomaticLiveFetch() ? "FINAL • +3H" : nil)
        } else {
            statusTitle = "NO LOCAL SNAPSHOT"
            statusTimestamp = ""
        }
    }

    private func refreshLiveAndPersist(force: Bool = false) async {
        guard !isLoadingLive else { return }

        if !force && shouldSkipAutomaticLiveFetch() {
            setCachedStatus(suffix: "FINAL • +3H")
            return
        }

        isLoadingLive = true
        defer { isLoadingLive = false }

        await webSession.ensureSessionReady()
        let token = await webSession.extractToken()
        let url = "\(QFXConfig.seatLayoutURL)/\(currentShow.ss_id)"

        guard let rawPayload = try? await webSession.fetchJSON(url: url, token: token) else {
            if !seats.isEmpty && !isLiveSynced {
                setCachedStatus(suffix: "OFFLINE")
            }
            return
        }

        let payload: [String: Any] = {
            if let inner = rawPayload["data"] as? [String: Any], inner["Records"] != nil {
                return inner
            }
            return rawPayload
        }()

        guard let records = payload["Records"] as? [[String: Any]] else { return }
        let realSeats = records.filter { s in
            let name = (s["sl_seat_name"] as? String ?? "").trimmingCharacters(in: .whitespaces)
            let srt = (s["srt_name"] as? String ?? "").lowercased()
            return !name.isEmpty && srt != "no seat"
        }

        guard !realSeats.isEmpty else {
            if !seats.isEmpty && !isLiveSynced {
                setCachedStatus(suffix: "ARCHIVED")
            }
            return
        }

        var soldSeats = 0, boSold = 0, onlSold = 0, otherSold = 0
        var boGross = 0.0, onlGross = 0.0, grossNPR = 0.0, netNPR = 0.0
        var tierPrices: [String: Double] = [:]
        var chCounts: [String: Int] = [:]
        var chGross: [String: Double] = [:]
        var parsedSeats: [SeatItem] = []

        for s in realSeats {
            let seatName = (s["sl_seat_name"] as? String ?? "").trimmingCharacters(in: .whitespaces)
            let tier = (s["sst_seat_type"] as? String ?? "Standard").trimmingCharacters(in: .whitespaces)
            let posPrice = s["posSeatPrice"] as? [String: Any]
            let price = (s["seat_price"] as? Double) ?? Double("\(s["seat_price"] ?? "")") ?? (posPrice?["seat_price"] as? Double) ?? 0
            let net = (s["seat_net_price"] as? Double) ?? Double("\(s["seat_net_price"] ?? "")") ?? (posPrice?["seat_net_price"] as? Double) ?? 0
            if price > 0 { tierPrices[tier] = price }

            let stStr = "\(s["sl_seat_status"] ?? "0")".trimmingCharacters(in: .whitespaces)
            let reserveTypeStr = "\(s["seat_reserve_type_id"] ?? "")".trimmingCharacters(in: .whitespaces)
            let isDone = (s["is_booking_done"] as? Bool) ?? ((s["is_booking_done"] as? Int ?? 0) == 1)
            let isSold = isDone || ["1", "2", "booked", "sold"].contains(stStr.lowercased())
            let isHold = !isSold && (reserveTypeStr == "8" || !["0", "", "available"].contains(stStr.lowercased()))

            let rawCh = (s["booking_channel"] as? String ?? "").trimmingCharacters(in: .whitespaces)
            let chId = s["booking_channel_id"] != nil ? "\(s["booking_channel_id"]!)" : nil
            let bCol = (s["booking_color"] as? String ?? "").trimmingCharacters(in: .whitespaces)
            let grp = isSold
                ? QFXHelpers.classifyChannel(channelName: rawCh, channelId: chId, bookingColor: bCol)
                : (isHold ? "HOLD" : "AVAILABLE")

            if isSold {
                soldSeats += 1
                grossNPR += price
                netNPR += net
                let label = rawCh.isEmpty ? "UNKNOWN" : rawCh
                chCounts[label, default: 0] += 1
                chGross[label, default: 0] += price

                if grp == "BOXOFFICE" {
                    boSold += 1; boGross += price
                } else if grp == "ONLINE" {
                    onlSold += 1; onlGross += price
                } else {
                    otherSold += 1
                }
            }

            let rowVal = (s["sl_row_num"] as? Int) ?? (s["sl_row_index"] as? Int)
            let colVal = (s["sl_col_num"] as? Int) ?? (s["sl_col_index"] as? Int)
            parsedSeats.append(SeatItem(
                seat: seatName, row: rowVal, col: colVal, tier: tier,
                price: price, net: net, sold: isSold, hold: isHold,
                status: stStr, channel: rawCh, channel_id: chId, group: grp
            ))
        }

        let isoNow = ISO8601DateFormatter().string(from: Date())
        var nextShow = currentShow
        if let firstSeat = realSeats.first {
            if nextShow.cinema_id.isEmpty, let cid = firstSeat["cinema_id"] ?? firstSeat["sl_cinema_id"] {
                let s = "\(cid)".trimmingCharacters(in: .whitespacesAndNewlines)
                if !s.isEmpty && s != "<null>" { nextShow.cinema_id = s }
            }
            if nextShow.screen_id.isEmpty, let sid = firstSeat["screen_id"] ?? firstSeat["sl_screen_id"] {
                let s = "\(sid)".trimmingCharacters(in: .whitespacesAndNewlines)
                if !s.isEmpty && s != "<null>" { nextShow.screen_id = s }
            }
            if nextShow.seat_layout_id.isEmpty,
               let slid = payload["seat_layout_id"] ?? firstSeat["seat_layout_id"] ?? firstSeat["sl_seat_layout_id"] ?? firstSeat["sl_id"] {
                let s = "\(slid)".trimmingCharacters(in: .whitespacesAndNewlines)
                if !s.isEmpty && s != "<null>" { nextShow.seat_layout_id = s }
            }
        }
        nextShow.capacity = realSeats.count
        nextShow.sold = soldSeats
        nextShow.boxoffice_sold = boSold
        nextShow.online_sold = onlSold
        nextShow.other_sold = otherSold
        nextShow.boxoffice_gross = (boGross * 100).rounded() / 100
        nextShow.online_gross = (onlGross * 100).rounded() / 100
        nextShow.gross_npr = (grossNPR * 100).rounded() / 100
        nextShow.net_npr = (netNPR * 100).rounded() / 100
        nextShow.channel_counts = chCounts
        nextShow.channel_gross = chGross
        nextShow.channel_breakdown = QFXHelpers.formatChannelBreakdown(chCounts)
        nextShow.has_seat_snapshot = true
        nextShow.snapshot_saved_at = isoNow
        nextShow.transient_snapshot = parsedSeats
        if !tierPrices.isEmpty {
            nextShow.ticket_prices = tierPrices.map { "\($0.key): \(Int($0.value))" }.joined(separator: ", ")
        }
        nextShow.occupancy_pct = nextShow.capacity > 0
            ? (Double(nextShow.sold) / Double(nextShow.capacity) * 1000).rounded() / 10
            : 0

        let persistedShow = await storage.persistLiveSeatRefresh(show: nextShow, snapshot: parsedSeats)

        self.seats = parsedSeats
        self.currentShow = persistedShow
        if let prev = inspectedSeat {
            self.inspectedSeat = parsedSeats.first(where: { $0.seat == prev.seat })
        }
        self.isLiveSynced = true

        let tf = DateFormatter()
        tf.dateFormat = "yyyy-MM-dd h:mm:ss a"
        self.statusTitle = "LIVE • SAVED"
        self.statusTimestamp = "Saved \(tf.string(from: Date()))"
    }
}