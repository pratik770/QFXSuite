import SwiftUI

struct SeatMapView: View {
    let show: ShowRecord

    @State private var seats: [SeatItem] = []
    @State private var sourceLabel: String = "Loading..."
    @State private var isLive = false
    @State private var isLoading = true
    @State private var colorMode: String = "CHANNEL"
    @State private var selectedSeat: SeatItem?
    @StateObject private var webSession = QFXWebSession()

    var body: some View {
        VStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(show.format.isEmpty ? show.movie : "\(show.movie) (\(show.format))")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(Color(hex: "#F9FAFB"))

                Text("\(show.cinema) (\(show.city)) • \(show.hall) • \(show.date) \(show.show_time)")
                    .font(.system(size: 11))
                    .foregroundColor(Color(hex: "#9CA3AF"))

                let sold = seats.filter(\.sold).count
                let bo = seats.filter { $0.sold && $0.group == "BOXOFFICE" }.count
                let onl = seats.filter { $0.sold && $0.group == "ONLINE" }.count
                let gross = seats.filter(\.sold).reduce(0.0) { $0 + $1.price }
                let occ = seats.isEmpty ? 0 : Double(sold) / Double(seats.count) * 100
                let onlPct = sold > 0 ? Double(onl) / Double(sold) * 100 : 0

                Text("\(sourceLabel): \(sold)/\(seats.count) (\(String(format: "%.1f", occ))%) • BO: \(bo) | ONL: \(onl) (\(Int(onlPct.rounded()))%) • NPR \(QFXHelpers.fmtNp(gross))")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(isLive ? Color(hex: "#34D399") : Color(hex: "#FBBF24"))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Color(hex: "#131926"))
            .cornerRadius(12)

            HStack {
                LegendPill(color: Color(hex: "#10B981"), label: "Available")
                Spacer()
                LegendPill(color: Color(hex: "#EF4444"), label: colorMode == "CHANNEL" ? "Box Office" : "Sold")
                Spacer()
                LegendPill(color: colorMode == "CHANNEL" ? Color(hex: "#3B82F6") : Color(hex: "#F59E0B"), label: colorMode == "CHANNEL" ? "Online" : "Hold/Res")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .background(Color(hex: "#161B26"))
            .cornerRadius(8)

            if isLoading {
                Spacer()
                ProgressView("Fetching live seat layout...")
                Spacer()
            } else if seats.isEmpty {
                Spacer()
                Text("0 seat records returned & no cached snapshot")
                    .foregroundColor(Color(hex: "#F87171"))
                Spacer()
            } else {
                ScrollView([.horizontal, .vertical]) {
                    VStack(spacing: 14) {
                        Text("▲    S C R E E N    ▲")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(Color(hex: "#93C5FD"))
                            .frame(width: 260, height: 24)
                            .background(Color(hex: "#1E3A8A"))
                            .cornerRadius(8)

                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(groupedRows(), id: \.key) { row in
                                HStack(spacing: 5) {
                                    Text(row.label)
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundColor(Color(hex: "#9CA3AF"))
                                        .frame(width: 28)

                                    ForEach(row.items) { seat in
                                        Button {
                                            selectedSeat = seat
                                        } label: {
                                            Text(seat.seat)
                                                .font(.system(size: 8, weight: .bold))
                                                .foregroundColor(seatForeground(seat))
                                                .frame(width: 36, height: 26)
                                                .background(seatBackground(seat))
                                                .cornerRadius(5)
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: 5)
                                                        .stroke(selectedSeat?.id == seat.id ? Color.white : Color.clear, lineWidth: 2)
                                                )
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .padding(16)
                }
                .background(Color(hex: "#0E131D"))
                .cornerRadius(12)
            }

            VStack(spacing: 3) {
                if let s = selectedSeat {
                    if s.sold {
                        Text("Seat \(s.seat)  •  SOLD via \(s.channel.isEmpty ? "UNKNOWN" : s.channel) [\(s.group)]")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(s.group == "BOXOFFICE" ? Color(hex: "#F87171") : Color(hex: "#60A5FA"))
                    } else if s.hold {
                        Text("Seat \(s.seat)  •  HOLD (\(s.status))  •  \(s.tier)")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(Color(hex: "#FBBF24"))
                    } else {
                        Text("Seat \(s.seat)  •  AVAILABLE  •  \(s.tier)")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(Color(hex: "#34D399"))
                    }
                    Text("\(s.tier)  •  Gross: NPR \(QFXHelpers.fmtNp(s.price)) (Net: NPR \(QFXHelpers.fmtNp(s.net)))  •  Row \(s.row ?? 0), Col \(s.col ?? 0)")
                        .font(.system(size: 11))
                        .foregroundColor(Color(hex: "#9CA3AF"))
                } else {
                    Text("Tap any seat tile above to inspect channel & price")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(Color(hex: "#F3F4F6"))
                    Text("BOXOFFICE vs WEBSITE USER / APP USER / Esewa API / KHALTI API")
                        .font(.system(size: 11))
                        .foregroundColor(Color(hex: "#9CA3AF"))
                }
            }
            .frame(maxWidth: .infinity)
            .padding(10)
            .background(Color(hex: "#131926"))
            .cornerRadius(10)
        }
        .padding(.horizontal, 12)
        .background(Color(hex: "#0B0F17").ignoresSafeArea())
        .navigationTitle("ID:\(show.ss_id) • \(show.hall)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button(colorMode == "CHANNEL" ? "Channel" : "Status") {
                    colorMode = (colorMode == "CHANNEL") ? "STATUS" : "CHANNEL"
                }
                Button("Copy") { copySeatSummary() }
                Button("Reload") {
                    Task { await loadSeats() }
                }
            }
        }
        .task { await loadSeats() }
    }

    private func loadSeats() async {
        isLoading = true
        if let cached = QFXStorage.shared.loadSeatSnapshot(for: show) {
            seats = cached.seat_snapshot
            isLive = false
            sourceLabel = "CACHED SNAPSHOT"
            isLoading = false
        }

        await webSession.ensureSessionReady()
        let token = await webSession.extractToken()

        if let payload = try? await webSession.fetchJSON(url: "\(QFXConfig.seatLayoutURL)/\(show.ss_id)", token: token, retries: 2),
           let records = payload["Records"] as? [[String: Any]], !records.isEmpty {
            var parsed: [SeatItem] = []
            for s in records {
                let name = (s["sl_seat_name"] as? String ?? "").trimmingCharacters(in: .whitespaces)
                let srt = (s["srt_name"] as? String ?? "").lowercased()
                if name.isEmpty || srt == "no seat" { continue }
                let stStr = "\(s["sl_seat_status"] ?? "0")"
                let isDone = (s["is_booking_done"] as? Bool) ?? ((s["is_booking_done"] as? Int ?? 0) == 1)
                let isSold = isDone || ["1", "2", "booked", "sold"].contains(stStr.lowercased())
                let isHold = !isSold && !["0", "", "available"].contains(stStr.lowercased())
                let rawCh = (s["booking_channel"] as? String ?? "").trimmingCharacters(in: .whitespaces)
                let chId = s["booking_channel_id"] != nil ? "\(s["booking_channel_id"]!)" : nil
                let bCol = (s["booking_color"] as? String ?? "").trimmingCharacters(in: .whitespaces)
                let grp = isSold ? QFXHelpers.classifyChannel(channelName: rawCh, channelId: chId, bookingColor: bCol) : "AVAILABLE"
                let posPrice = s["posSeatPrice"] as? [String: Any]
                let price = (s["seat_price"] as? Double) ?? Double("\(s["seat_price"] ?? "")") ?? (posPrice?["seat_price"] as? Double) ?? 0
                let net = (s["seat_net_price"] as? Double) ?? Double("\(s["seat_net_price"] ?? "")") ?? (posPrice?["seat_net_price"] as? Double) ?? 0

                parsed.append(SeatItem(
                    seat: name,
                    row: (s["sl_row_num"] as? Int) ?? (s["sl_row_index"] as? Int),
                    col: (s["sl_col_num"] as? Int) ?? (s["sl_col_index"] as? Int),
                    tier: (s["sst_seat_type"] as? String ?? "Standard").trimmingCharacters(in: .whitespaces),
                    price: price, net: net, sold: isSold, hold: isHold,
                    status: stStr, channel: rawCh, channel_id: chId, group: grp
                ))
            }
            if !parsed.isEmpty {
                seats = parsed
                isLive = true
                let df = DateFormatter(); df.dateFormat = "h:mm:ss a"
                sourceLabel = "LIVE (\(df.string(from: Date())))"
            }
        }
        isLoading = false
    }

    private func copySeatSummary() {
        let sold = seats.filter(\.sold).count
        let avail = seats.filter { !$0.sold && !$0.hold }.count
        let hold = seats.filter(\.hold).count
        let bo = seats.filter { $0.sold && $0.group == "BOXOFFICE" }.count
        let onl = seats.filter { $0.sold && $0.group == "ONLINE" }.count
        let gross = seats.filter(\.sold).reduce(0.0) { $0 + $1.price }
        let net = seats.filter(\.sold).reduce(0.0) { $0 + $1.net }
        let occ = seats.isEmpty ? 0 : Double(sold) / Double(seats.count) * 100
        let onlPct = sold > 0 ? Double(onl) / Double(sold) * 100 : 0

        let text = [
            "🎟️ Seat Map (\(sourceLabel)) — \(show.movie) (\(show.format)) [ID:\(show.ss_id)]",
            "📍 \(show.cinema) (\(show.city)) | \(show.hall)",
            "🕒 \(show.date) \(show.show_time)",
            "📊 Sold: \(QFXHelpers.fmtNp(sold))/\(QFXHelpers.fmtNp(seats.count)) (\(String(format: "%.1f", occ))%) | Avail: \(QFXHelpers.fmtNp(avail)) | Hold: \(QFXHelpers.fmtNp(hold))",
            "🎫 Channels: Box Office \(QFXHelpers.fmtNp(bo)) vs Online \(QFXHelpers.fmtNp(onl)) (\(String(format: "%.1f", onlPct))%)",
            "💰 Gross: NPR \(QFXHelpers.fmtNp(gross)) | Net: NPR \(QFXHelpers.fmtNp(net))"
        ].joined(separator: "\n")
        UIPasteboard.general.string = text
    }

    struct SeatRowGroup {
        let key: String
        let label: String
        let items: [SeatItem]
    }

    private func groupedRows() -> [SeatRowGroup] {
        var order: [String] = []
        var buckets: [String: [SeatItem]] = [:]
        for s in seats {
            let letter = QFXHelpers.extractRowLetter(s.seat)
            let pod = QFXHelpers.hasPodSuffix(s.seat)
            let key = "\(letter)_\(pod)_\(s.tier.lowercased())"
            if buckets[key] == nil { order.append(key) }
            buckets[key, default: []].append(s)
        }
        return order.map { k in
            let sorted = buckets[k]!.sorted { a, b in
                let ca = a.col ?? 9999, cb = b.col ?? 9999
                if ca != cb { return ca < cb }
                return QFXHelpers.naturalSeatNumber(a.seat) < QFXHelpers.naturalSeatNumber(b.seat)
            }
            let lbl = QFXHelpers.extractRowLetter(sorted.first?.seat ?? "")
            return SeatRowGroup(key: k, label: lbl, items: sorted)
        }
    }

    private func seatBackground(_ s: SeatItem) -> Color {
        if s.sold {
            if colorMode == "CHANNEL" && s.group == "ONLINE" { return Color(hex: "#3B82F6") }
            return Color(hex: "#EF4444")
        }
        if s.hold { return Color(hex: "#F59E0B") }
        return Color(hex: "#10B981")
    }

    private func seatForeground(_ s: SeatItem) -> Color {
        if s.sold { return .white }
        if s.hold { return Color(hex: "#111827") }
        return Color(hex: "#052E16")
    }
}

struct LegendPill: View {
    let color: Color
    let label: String
    var body: some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 4).fill(color).frame(width: 12, height: 12)
            Text(label).font(.system(size: 11, weight: .bold)).foregroundColor(Color(hex: "#E5E7EB"))
        }
    }
}