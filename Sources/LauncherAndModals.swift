import SwiftUI
import UniformTypeIdentifiers

struct LauncherView: View {
    @Binding var targetDate: String
    @Binding var rangeEndDate: String?
    let cachedShowCount: Int
    let cachedDateCount: Int
    let lastFullScanTimestamp: TimeInterval
    let lastBackupTimestamp: TimeInterval
    let driveLastSync: String
    let onOpenCalendar: () -> Void
    let onFullScan: () -> Void
    let onOpenSSIDScan: () -> Void
    let onOpenDashboard: () -> Void
    let onOpenAnalytics: () -> Void
    let onOpenIntelligence: () -> Void
    let onOpenPortArchive: () -> Void
    let onOpenDriveSync: () -> Void

    @ObservedObject private var storage = QFXStorage.shared
    @FocusState private var isDateFieldFocused: Bool
    @State private var showToolsSheet = false

    private var activeRangeDates: [String] {
        let start = targetDate.count == 10 ? targetDate : QFXHelpers.todayString()
        if let end = rangeEndDate, end.count == 10, end != start {
            return QFXScraperEngine.expandDateRange(start: start, end: end)
        }
        return [start]
    }

    var body: some View {
        let effectiveShowCount = max(cachedShowCount, storage.totalIndexedShowCount)
        let effectiveDateCount = max(cachedDateCount, storage.availableDates.count)

        TimelineView(.periodic(from: .now, by: 60)) { context in
            let spanDates = activeRangeDates
            let isMultiDay = spanDates.count > 1

            ScrollView {
                VStack(spacing: 15) {
                    Spacer(minLength: 16)
                    Text("🎬 Scraper2.0")
                        .font(.system(size: 24, weight: .bold))
                        .foregroundColor(Color(hex: "#F9FAFB"))

                    Text("Select target date or range via calendar, run scan, or open dashboard & analytics")
                        .font(.system(size: 13))
                        .foregroundColor(Color(hex: "#9CA3AF"))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 16)

                    VStack(spacing: 8) {
                        HStack(spacing: 10) {
                            Text(isMultiDay ? "Start Date:" : "Target Date:")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundColor(Color(hex: "#D1D5DB"))

                            HStack(spacing: 4) {
                                TextField("YYYY-MM-DD", text: $targetDate)
                                    .font(.system(size: 15, weight: .bold, design: .monospaced))
                                    .foregroundColor(.white)
                                    .keyboardType(.numberPad)
                                    .multilineTextAlignment(.center)
                                    .focused($isDateFieldFocused)
                                    .onChange(of: targetDate) { _, newValue in
                                        let formatted = Self.formatDateInput(newValue)
                                        if formatted != newValue {
                                            targetDate = formatted
                                        }
                                    }

                                if !targetDate.isEmpty {
                                    Button {
                                        targetDate = ""
                                        rangeEndDate = nil
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .font(.system(size: 15))
                                            .foregroundColor(Color(hex: "#9CA3AF"))
                                    }
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 8)
                            .background(Color(hex: "#1F2937"))
                            .cornerRadius(8)

                            Button {
                                isDateFieldFocused = false
                                onOpenCalendar()
                            } label: {
                                Text("📅")
                                    .font(.system(size: 18))
                                    .frame(width: 44, height: 38)
                                    .background(Color(hex: "#2563EB"))
                                    .cornerRadius(8)
                            }
                        }

                        if isMultiDay {
                            HStack(spacing: 6) {
                                Text("📆 Range: \(spanDates.first!) → \(spanDates.last!) (\(spanDates.count) days)")
                                    .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                                    .foregroundColor(Color(hex: "#34D399"))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)

                                Spacer()

                                Button("Clear Range") {
                                    rangeEndDate = nil
                                }
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(Color(hex: "#FBBF24"))
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(Color(hex: "#064E3B").opacity(0.45))
                            .cornerRadius(7)
                        }
                    }
                    .padding(12)
                    .background(Color(hex: "#131926"))
                    .cornerRadius(12)

                    ActionCardButton(
                        title: isMultiDay ? "🔍 Run Full Scan (\(spanDates.count) Days)" : "🔍 Run Full Scan",
                        trailingBadge: Self.formatLastDoneBadge(timestamp: lastFullScanTimestamp, now: context.date),
                        subtitle: isMultiDay
                            ? "Fetches all shows, channels & seat plans from \(spanDates.first!) to \(spanDates.last!)"
                            : "Re-fetches all QFX shows, channels & seat plans from scratch for Target Date",
                        color: Color(hex: "#0F766E"),
                        action: {
                            isDateFieldFocused = false
                            onFullScan()
                        }
                    )

                    ActionCardButton(
                        title: "📊 Dashboard (\(QFXHelpers.fmtNp(effectiveShowCount)) cached)",
                        subtitle: "Browse cached box office reports, channels & tap shows for live/cached seat map",
                        color: Color(hex: "#2563EB"),
                        action: {
                            isDateFieldFocused = false
                            onOpenDashboard()
                        }
                    )

                    ActionCardButton(
                        title: "📈 Analytics (\(effectiveDateCount) days)",
                        subtitle: "Multi-day trends, calendar heatmap, BO vs Online split, Cinema & City rankings",
                        color: Color(hex: "#7C3AED"),
                        action: {
                            isDateFieldFocused = false
                            onOpenAnalytics()
                        }
                    )

                    ActionCardButton(
                        title: "🧠 QFX Intelligence",
                        trailingBadge: "NEW BI",
                        subtitle: "Overview, Day-1 curves, movie lifecycles, showtime heatmap & data explorer",
                        color: Color(hex: "#4F46E5"),
                        action: {
                            isDateFieldFocused = false
                            onOpenIntelligence()
                        }
                    )

                    ActionCardButton(
                        title: "☁️ Google Drive Incremental Sync",
                        trailingBadge: Self.formatLastDoneBadge(timestamp: lastBackupTimestamp, now: context.date),
                        subtitle: "Uploads only new/changed files (SHA-256 diff) • \(driveLastSync)",
                        color: Color(hex: "#0284C7"),
                        action: {
                            isDateFieldFocused = false
                            onOpenDriveSync()
                        }
                    )

                    ActionCardButton(
                        title: "🛠️ Tools",
                        trailingBadge: "4 utilities",
                        subtitle: "Scan by SSID, Port Historical Archive, Rebuild SQLite Index & Repair NPR 0 Gross",
                        color: Color(hex: "#334155"),
                        action: {
                            isDateFieldFocused = false
                            showToolsSheet = true
                        }
                    )

                    Spacer(minLength: 16)
                }
                .padding(.horizontal, 20)
                .frame(maxWidth: 480)
            }
            .scrollDismissesKeyboard(.interactively)
            .contentShape(Rectangle())
            .onTapGesture {
                isDateFieldFocused = false
            }
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") {
                        isDateFieldFocused = false
                    }
                    .font(.system(size: 15, weight: .bold))
                }
            }
            .sheet(isPresented: $showToolsSheet) {
                ToolsModalView(
                    effectiveShowCount: effectiveShowCount,
                    onOpenSSIDScan: {
                        showToolsSheet = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            onOpenSSIDScan()
                        }
                    },
                    onOpenPortArchive: {
                        showToolsSheet = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            onOpenPortArchive()
                        }
                    }
                )
                .preferredColorScheme(.dark)
            }
        }
    }

    static func formatLastDoneBadge(timestamp: TimeInterval, now: Date) -> String? {
        guard timestamp > 0 else { return nil }
        let date = Date(timeIntervalSince1970: timestamp)
        let tf = DateFormatter()
        tf.dateFormat = "h:mm a"
        let timeStr = tf.string(from: date)

        let elapsed = max(0, now.timeIntervalSince(date))
        let totalMins = Int(elapsed / 60)
        let relStr: String
        if totalMins < 1 {
            relStr = "just now"
        } else if totalMins < 60 {
            relStr = "\(totalMins)m ago"
        } else {
            let hrs = totalMins / 60
            let mins = totalMins % 60
            if mins == 0 {
                relStr = hrs == 1 ? "1 hr ago" : "\(hrs) hrs ago"
            } else {
                relStr = "\(hrs)h \(mins)m ago"
            }
        }
        return "last done at \(timeStr) (\(relStr))"
    }

    static func formatDateInput(_ raw: String) -> String {
        let digits = String(raw.filter(\.isNumber).prefix(8))
        var result = ""
        for (idx, ch) in digits.enumerated() {
            if idx == 4 || idx == 6 {
                result.append("-")
            }
            result.append(ch)
        }
        return result
    }
}

// MARK: - Tools Modal (Scan by SSID, Port Archive, Rebuild Index, Repair NPR 0 Gross)
struct ToolsModalView: View {
    let effectiveShowCount: Int
    let onOpenSSIDScan: () -> Void
    let onOpenPortArchive: () -> Void

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var storage = QFXStorage.shared
    @State private var showRebuildConfirm = false
    @State private var isRebuildingIndex = false
    @State private var rebuildStatusBanner: String? = nil

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    ActionCardButton(
                        title: "🎯 Scan by SSID",
                        subtitle: "Fetch single ss_id or range (e.g. 206000-206400), skipping cached SSIDs",
                        color: Color(hex: "#D97706"),
                        action: {
                            onOpenSSIDScan()
                        }
                    )

                    ActionCardButton(
                        title: "📦 Port Historical Archive",
                        subtitle: "Convert raw SSID range folders, ZIPs & JSONs into deduplicated QFXSuite format",
                        color: Color(hex: "#059669"),
                        action: {
                            onOpenPortArchive()
                        }
                    )

                    ActionCardButton(
                        title: isRebuildingIndex ? "⏳ Rebuilding SQLite Index..." : "🔄 Rebuild SQLite Index",
                        trailingBadge: "\(QFXHelpers.fmtNp(effectiveShowCount)) rows",
                        subtitle: rebuildStatusBanner ?? "Re-indexes all state/*.json files on disk into qfx_index.sqlite",
                        color: isRebuildingIndex ? Color(hex: "#374151") : Color(hex: "#334155"),
                        action: {
                            guard !isRebuildingIndex else { return }
                            showRebuildConfirm = true
                        }
                    )
                    .disabled(isRebuildingIndex)

                    VStack(spacing: 5) {
                        ZeroGrossRepairButton()
                        Text("Scans cached state/*.json and seat layouts to fix missing NPR 0 gross values")
                            .font(.system(size: 11))
                            .foregroundColor(Color(hex: "#9CA3AF"))
                            .multilineTextAlignment(.center)
                    }

                    Spacer(minLength: 16)
                }
                .padding(.horizontal, 20)
                .padding(.top, 16)
                .frame(maxWidth: 480)
            }
            .background(Color(hex: "#0B0F17").ignoresSafeArea())
            .navigationTitle("Tools")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .disabled(isRebuildingIndex)
                }
            }
            .alert("Rebuild SQLite Index?", isPresented: $showRebuildConfirm) {
                Button("Cancel", role: .cancel) {}
                Button("Rebuild Now") {
                    isRebuildingIndex = true
                    rebuildStatusBanner = "Scanning state/*.json and rebuilding qfx_index.sqlite..."
                    Task {
                        let rep = await storage.rebuildSQLiteIndex()
                        isRebuildingIndex = false
                        if rep.insertedRows > 0 {
                            rebuildStatusBanner = "✅ Indexed \(QFXHelpers.fmtNp(rep.insertedRows)) shows across \(rep.distinctDates) days (from \(rep.stateFilesFound) state files)"
                        } else {
                            let detail = !rep.sqliteError.isEmpty
                                ? "SQLite: \(rep.sqliteError)"
                                : (!rep.sampleDecodeError.isEmpty ? "Decode: \(rep.sampleDecodeError)" : "Path: \(rep.searchedPath)")
                            rebuildStatusBanner = "⚠️ 0 rows (state:\(rep.stateFilesFound), seat:\(rep.seatFilesFound), csv:\(rep.csvFilesFound)) • \(detail)"
                        }
                    }
                }
            } message: {
                Text("This safely re-reads all JSON files in your state/ folder and refreshes qfx_index.sqlite without deleting any scraped files.")
            }
        }
    }
}

struct ActionCardButton: View {
    let title: String
    var trailingBadge: String? = nil
    let subtitle: String
    let color: Color
    let action: () -> Void

    var body: some View {
        VStack(spacing: 5) {
            Button(action: action) {
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    Text(title)
                        .font(.system(size: 15.5, weight: .bold))
                        .foregroundColor(.white)
                        .multilineTextAlignment(.center)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)

                    if let badge = trailingBadge {
                        Text(badge)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundColor(Color.white.opacity(0.95))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.black.opacity(0.28))
                            .cornerRadius(7)
                            .lineLimit(1)
                            .minimumScaleFactor(0.72)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity, alignment: .center)
                .frame(height: 50)
                .background(color)
                .cornerRadius(12)
            }
            Text(subtitle)
                .font(.system(size: 11))
                .foregroundColor(Color(hex: "#9CA3AF"))
                .multilineTextAlignment(.center)
        }
    }
}