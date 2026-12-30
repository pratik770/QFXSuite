import SwiftUI
import UIKit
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
                        trailingBadge: "6 utilities",
                        subtitle: "Scan by SSID, SSID Lookup, Port Archive, Backup ZIP, Rebuild SQLite & Repair Gross",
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

// MARK: - Tools Modal (Scan by SSID, SSID Lookup & Gaps, Port Archive, Backup to ZIP, Rebuild Index, Repair NPR 0 Gross)
struct ToolsModalView: View {
    let effectiveShowCount: Int
    let onOpenSSIDScan: () -> Void
    let onOpenPortArchive: () -> Void

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var storage = QFXStorage.shared
    @State private var showSSIDLookup = false
    @State private var showRebuildConfirm = false
    @State private var isRebuildingIndex = false
    @State private var rebuildStatusBanner: String? = nil

    @State private var isCreatingBackupZIP = false
    @State private var backupStatusBanner: String? = nil
    @State private var backupZipURL: URL? = nil
    @State private var showBackupShareSheet = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    ActionCardButton(
                        title: "🎯 Scan by SSID",
                        subtitle: "Single ID, range, or Till End (auto-stop after consecutive empties)",
                        color: Color(hex: "#D97706"),
                        action: {
                            onOpenSSIDScan()
                        }
                    )

                    ActionCardButton(
                        title: "🔎 SSID Lookup & Missing Check",
                        subtitle: "Search cached shows by ss_id, find missing SSIDs in a range & copy them",
                        color: Color(hex: "#2563EB"),
                        action: {
                            showSSIDLookup = true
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
                        title: isCreatingBackupZIP ? "⏳ Creating Backup ZIP..." : "🗜️ Backup Data to ZIP",
                        subtitle: backupStatusBanner ?? "Compresses the entire local Documents folder into one .zip to save to Files",
                        color: isCreatingBackupZIP ? Color(hex: "#374151") : Color(hex: "#0D9488"),
                        action: {
                            guard !isCreatingBackupZIP else { return }
                            startBackupToZIP()
                        }
                    )
                    .disabled(isCreatingBackupZIP)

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
                        .disabled(isRebuildingIndex || isCreatingBackupZIP)
                }
            }
            .sheet(isPresented: $showSSIDLookup) {
                SSIDLookupAndGapView()
                    .preferredColorScheme(.dark)
            }
            .sheet(isPresented: $showBackupShareSheet) {
                if let url = backupZipURL {
                    ZipShareSheet(url: url)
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

    private func startBackupToZIP() {
        isCreatingBackupZIP = true
        backupStatusBanner = "Compressing Documents folder..."

        Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            guard let docsURL = fm.urls(for: .documentDirectory, in: .userDomainMask).first else {
                await MainActor.run {
                    isCreatingBackupZIP = false
                    backupStatusBanner = "⚠️ Could not locate Documents folder."
                }
                return
            }

            let df = DateFormatter()
            df.dateFormat = "yyyy-MM-dd_HHmm"
            let zipName = "QFXSuite_Backup_\(df.string(from: Date())).zip"
            let destURL = fm.temporaryDirectory.appendingPathComponent(zipName)
            try? fm.removeItem(at: destURL)

            var coordError: NSError?
            var copyError: Error?

            let coordinator = NSFileCoordinator()
            coordinator.coordinate(readingItemAt: docsURL, options: .forUploading, error: &coordError) { tempZipURL in
                do {
                    try fm.copyItem(at: tempZipURL, to: destURL)
                } catch {
                    copyError = error
                }
            }

            await MainActor.run {
                isCreatingBackupZIP = false
                if let err = coordError ?? copyError {
                    backupStatusBanner = "⚠️ ZIP failed: \(err.localizedDescription)"
                    return
                }
                let sizeBytes = (try? fm.attributesOfItem(atPath: destURL.path)[.size] as? Int64) ?? 0
                let sizeMB = String(format: "%.1f MB", Double(sizeBytes) / (1024.0 * 1024.0))
                backupStatusBanner = "✅ Ready: \(zipName) (\(sizeMB))"
                backupZipURL = destURL
                showBackupShareSheet = true
            }
        }
    }
}

private struct ZipShareSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

// MARK: - SSID Lookup & Missing Range Checker (with Copy Support)
struct SSIDLookupAndGapView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var storage = QFXStorage.shared

    @State private var searchText: String = ""
    @State private var searchResults: [ShowRecord] = []
    @State private var hasSearched: Bool = false

    @State private var rangeStartText: String = ""
    @State private var rangeEndText: String = ""
    @State private var missingSSIDs: [Int] = []
    @State private var checkedRange: Bool = false
    @State private var copyFeedback: String? = nil

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    searchBySSIDCard
                    missingSSIDsCard

                    if let msg = copyFeedback {
                        Text(msg)
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundColor(Color(hex: "#34D399"))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Color(hex: "#064E3B").opacity(0.6))
                            .cornerRadius(8)
                    }
                }
                .padding(16)
            }
            .background(Color(hex: "#0B0F17").ignoresSafeArea())
            .navigationTitle("SSID Lookup & Gaps")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private var searchBySSIDCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Search Show by SSID")
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(.white)

            HStack(spacing: 8) {
                TextField("e.g. 206400", text: $searchText)
                    .font(.system(size: 15, weight: .bold, design: .monospaced))
                    .foregroundColor(.white)
                    .keyboardType(.numberPad)
                    .padding(.horizontal, 12)
                    .frame(height: 42)
                    .background(Color(hex: "#1F2937"))
                    .cornerRadius(9)

                Button("Search") {
                    let queryID = searchText.trimmingCharacters(in: .whitespaces)
                    if !queryID.isEmpty {
                        searchResults = storage.cachedShowsList.filter { $0.ss_id == queryID }
                        hasSearched = true
                    }
                }
                .font(.system(size: 13.5, weight: .bold))
                .foregroundColor(.white)
                .frame(width: 84, height: 42)
                .background(Color(hex: "#2563EB"))
                .cornerRadius(9)
            }

            if hasSearched {
                if searchResults.isEmpty {
                    Text("No show found in database for SSID \(searchText).")
                        .font(.system(size: 12))
                        .foregroundColor(Color(hex: "#F87171"))
                } else {
                    ForEach(searchResults, id: \.ss_id) { show in
                        searchResultRow(show)
                    }
                }
            }
        }
        .padding(14)
        .background(Color(hex: "#131926"))
        .cornerRadius(12)
    }

    private func searchResultRow(_ show: ShowRecord) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("\(show.movie) (SSID: \(show.ss_id))")
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundColor(.white)
                Spacer()
                Button {
                    UIPasteboard.general.string = "\(show.ss_id)"
                    showCopied("Copied SSID \(show.ss_id)")
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 13))
                        .foregroundColor(Color(hex: "#93C5FD"))
                }
            }
            Text("\(show.date) • \(show.cinema) • \(show.show_time)")
                .font(.system(size: 11.5))
                .foregroundColor(Color(hex: "#9CA3AF"))
            Text("Gross: NPR \(QFXHelpers.fmtNp(show.gross_npr))")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundColor(Color(hex: "#34D399"))
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(hex: "#1F2937"))
        .cornerRadius(8)
    }

    private var missingSSIDsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Find Missing SSIDs in Range")
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(.white)

            HStack(spacing: 8) {
                TextField("Start SSID", text: $rangeStartText)
                    .font(.system(size: 14, weight: .bold, design: .monospaced))
                    .foregroundColor(.white)
                    .keyboardType(.numberPad)
                    .padding(.horizontal, 10)
                    .frame(height: 42)
                    .background(Color(hex: "#1F2937"))
                    .cornerRadius(9)

                Text("→")
                    .foregroundColor(Color(hex: "#9CA3AF"))

                TextField("End SSID", text: $rangeEndText)
                    .font(.system(size: 14, weight: .bold, design: .monospaced))
                    .foregroundColor(.white)
                    .keyboardType(.numberPad)
                    .padding(.horizontal, 10)
                    .frame(height: 42)
                    .background(Color(hex: "#1F2937"))
                    .cornerRadius(9)
            }

            Button("Scan Range for Missing SSIDs") {
                if let s = Int(rangeStartText.trimmingCharacters(in: .whitespaces)),
                   let e = Int(rangeEndText.trimmingCharacters(in: .whitespaces)) {
                    let lo = min(s, e)
                    let hi = max(s, e)
                    let existing = Set(storage.cachedShowsList.map(\.ss_id))
                    missingSSIDs = (lo...hi).filter { !existing.contains(String($0)) }
                    checkedRange = true
                }
            }
            .font(.system(size: 14, weight: .bold))
            .foregroundColor(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .background(Color(hex: "#D97706"))
            .cornerRadius(9)

            if checkedRange {
                missingSSIDsResultView
            }
        }
        .padding(14)
        .background(Color(hex: "#131926"))
        .cornerRadius(12)
    }

    @ViewBuilder
    private var missingSSIDsResultView: some View {
        if missingSSIDs.isEmpty {
            Text("✅ No missing SSIDs in this range!")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundColor(Color(hex: "#34D399"))
        } else {
            Text("Missing \(QFXHelpers.fmtNp(missingSSIDs.count)) SSIDs:")
                .font(.system(size: 12.5, weight: .bold))
                .foregroundColor(Color(hex: "#FBBF24"))

            HStack(spacing: 8) {
                Button {
                    let listText = missingSSIDs.map(String.init).joined(separator: ", ")
                    UIPasteboard.general.string = listText
                    showCopied("Copied \(QFXHelpers.fmtNp(missingSSIDs.count)) SSIDs!")
                } label: {
                    Label("Copy List", systemImage: "doc.on.doc")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 36)
                        .background(Color(hex: "#2563EB"))
                        .cornerRadius(8)
                }

                Button {
                    let compact = Self.compactRanges(from: missingSSIDs)
                    UIPasteboard.general.string = compact
                    showCopied("Copied compact ranges!")
                } label: {
                    Label("Copy Ranges", systemImage: "text.badge.checkmark")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 36)
                        .background(Color(hex: "#059669"))
                        .cornerRadius(8)
                }
            }

            let previewText = missingSSIDs.prefix(200).map(String.init).joined(separator: ", ")
                + (missingSSIDs.count > 200 ? " … (+\(missingSSIDs.count - 200) more)" : "")

            Text(previewText)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundColor(Color(hex: "#D1D5DB"))
                .textSelection(.enabled)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(hex: "#1F2937"))
                .cornerRadius(8)
        }
    }

    private func showCopied(_ message: String) {
        copyFeedback = "✅ \(message)"
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            if copyFeedback == "✅ \(message)" {
                copyFeedback = nil
            }
        }
    }

    private static func compactRanges(from sortedIDs: [Int]) -> String {
        guard !sortedIDs.isEmpty else { return "" }
        var parts: [String] = []
        var start = sortedIDs[0]
        var prev = sortedIDs[0]
        for id in sortedIDs.dropFirst() {
            if id == prev + 1 {
                prev = id
            } else {
                parts.append(start == prev ? "\(start)" : "\(start)-\(prev)")
                start = id
                prev = id
            }
        }
        parts.append(start == prev ? "\(start)" : "\(start)-\(prev)")
        return parts.joined(separator: ", ")
    }
}

// MARK: - In-App Historical Archive Port Modal
struct PortArchiveModalView: View {
    enum PickerTarget: String, Identifiable {
        case folder
        case files
        var id: String { rawValue }
    }

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var storage = QFXStorage.shared

    @State private var activePicker: PickerTarget? = nil
    @State private var skipExistingSSIDs = true
    @State private var writeSeatLayouts = true
    @State private var isPorting = false
    @State private var statusText = "Select an archive folder (containing SSID subfolders) or ZIP/JSON files to port into Scraper2.0."
    @State private var lastStats: PortArchiveStats?

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Port Raw Archive into QFXSuite")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(.white)

                    Text("Automatically parses raw QFX API JSONs inside folders or ZIP archives, deduplicates ss_id entries, normalizes cinema/city names, generates compact hall blueprints, and updates SQLite.")
                        .font(.system(size: 11.5))
                        .foregroundColor(Color(hex: "#9CA3AF"))
                }
                .padding(12)
                .background(Color(hex: "#131926"))
                .cornerRadius(12)

                VStack(spacing: 10) {
                    Toggle(isOn: $skipExistingSSIDs) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Skip already-ported SSIDs")
                                .font(.system(size: 13.5, weight: .bold))
                                .foregroundColor(.white)
                            Text("Ignores duplicate ss_id entries already present in state/*.json")
                                .font(.system(size: 11))
                                .foregroundColor(Color(hex: "#9CA3AF"))
                        }
                    }
                    .tint(Color(hex: "#059669"))

                    Divider().background(Color(hex: "#1F2937"))

                    Toggle(isOn: $writeSeatLayouts) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Generate deduplicated seat maps")
                                .font(.system(size: 13.5, weight: .bold))
                                .foregroundColor(.white)
                            Text("Writes hall_layouts/ blueprints + compact seat_states (~1–2 KB/show)")
                                .font(.system(size: 11))
                                .foregroundColor(Color(hex: "#9CA3AF"))
                        }
                    }
                    .tint(Color(hex: "#059669"))
                }
                .padding(12)
                .background(Color(hex: "#131926"))
                .cornerRadius(12)

                HStack(spacing: 10) {
                    Button {
                        activePicker = .folder
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "folder.badge.plus")
                            Text("Select Folder")
                        }
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(isPorting ? Color(hex: "#374151") : Color(hex: "#059669"))
                        .cornerRadius(11)
                    }
                    .buttonStyle(.plain)
                    .disabled(isPorting)

                    Button {
                        activePicker = .files
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "doc.zipper")
                            Text("Select ZIP / JSON")
                        }
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(isPorting ? Color(hex: "#374151") : Color(hex: "#2563EB"))
                        .cornerRadius(11)
                    }
                    .buttonStyle(.plain)
                    .disabled(isPorting)
                }

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        if isPorting {
                            ProgressView()
                                .tint(Color(hex: "#34D399"))
                        }
                        Text(statusText)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundColor(Color(hex: "#34D399"))
                    }

                    if let st = lastStats {
                        Divider().background(Color(hex: "#1F2937"))
                        Text("• Files scanned: \(QFXHelpers.fmtNp(st.scannedFiles))")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundColor(.white)
                        Text("• New shows ported: \(QFXHelpers.fmtNp(st.importedShows)) across \(QFXHelpers.fmtNp(st.distinctDates)) day(s)")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundColor(Color(hex: "#34D399"))
                        Text("• Duplicate SSIDs skipped: \(QFXHelpers.fmtNp(st.skippedDuplicates))")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundColor(Color(hex: "#9CA3AF"))
                        Text("• New hall blueprints: \(st.newBlueprints) • Time: \(String(format: "%.1f", st.elapsedSeconds))s")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundColor(Color(hex: "#60A5FA"))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(Color(hex: "#131926"))
                .cornerRadius(12)

                Spacer()
            }
            .padding(16)
            .background(Color(hex: "#0B0F17").ignoresSafeArea())
            .navigationTitle("Port Historical Archive")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .disabled(isPorting)
                }
            }
            .sheet(item: $activePicker) { mode in
                switch mode {
                case .folder:
                    FolderDocumentPicker { urls in
                        activePicker = nil
                        if !urls.isEmpty {
                            startPort(urls: urls)
                        }
                    }
                case .files:
                    ArchiveFilesDocumentPicker { urls in
                        activePicker = nil
                        if !urls.isEmpty {
                            startPort(urls: urls)
                        }
                    }
                }
            }
        }
    }

    private func startPort(urls: [URL]) {
        isPorting = true
        lastStats = nil
        statusText = "Starting archive conversion..."
        Task {
            let stats = await storage.portHistoricalArchive(
                urls: urls,
                skipExistingSSIDs: skipExistingSSIDs,
                writeSeatLayouts: writeSeatLayouts
            ) { msg in
                Task { @MainActor in
                    statusText = msg
                }
            }
            lastStats = stats
            isPorting = false
            statusText = "✅ Port complete! \(QFXHelpers.fmtNp(stats.importedShows)) shows ready in Scraper2.0."
        }
    }
}

struct ScanBySSIDModalView: View {
    let defaultDate: String
    let onStartScan: (_ ssids: [Int], _ skipCached: Bool) -> Void
    var onStartTillEndScan: ((_ startSSID: Int, _ maxConsecutiveEmpty: Int, _ skipCached: Bool) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @AppStorage("qfx_last_ssid_input") private var ssidInput: String = ""
    @AppStorage("qfx_ssid_skip_cached") private var skipCached: Bool = true
    @AppStorage("qfx_ssid_till_end_mode") private var isTillEndMode: Bool = false
    @AppStorage("qfx_ssid_stop_empty_count") private var maxConsecutiveEmpty: Int = QFXScraperEngine.defaultConsecutiveEmptyLimit
    @FocusState private var isInputFocused: Bool

    var body: some View {
        let parsedIDs = QFXScraperEngine.parseSSIDInput(ssidInput)
        let startSSIDInt = Int(ssidInput.trimmingCharacters(in: .whitespacesAndNewlines)) ?? parsedIDs.first ?? 0

        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Picker("Scan Mode", selection: $isTillEndMode) {
                        Text("Range / List").tag(false)
                        Text("Till End (Auto-Stop)").tag(true)
                    }
                    .pickerStyle(.segmented)

                    VStack(alignment: .leading, spacing: 8) {
                        Text(isTillEndMode ? "Enter Starting Show Schedule ID (ss_id)" : "Enter Show Schedule ID (ss_id) or Range")
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundColor(.white)

                        Text(isTillEndMode
                             ? "Scans upward from the Start SSID (clamped to \(QFXScraperEngine.lowestValidSSID)) until it hits consecutive empty SSIDs. Prompts with ETA every 5,000 SSIDs."
                             : "Supports a single ID (e.g. 206400), an ascending or descending range (e.g. 206000-206400 or 206400-206000), or comma-separated values.")
                            .font(.system(size: 11.5))
                            .foregroundColor(Color(hex: "#9CA3AF"))
                            .fixedSize(horizontal: false, vertical: true)

                        HStack(spacing: 8) {
                            TextField(isTillEndMode ? "e.g. 106533" : "e.g. 206000-206400", text: $ssidInput)
                                .font(.system(size: 15, weight: .bold, design: .monospaced))
                                .foregroundColor(.white)
                                .keyboardType(isTillEndMode ? .numberPad : .numbersAndPunctuation)
                                .autocorrectionDisabled()
                                .textInputAutocapitalization(.never)
                                .focused($isInputFocused)

                            if !ssidInput.isEmpty {
                                Button {
                                    ssidInput = ""
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 16))
                                        .foregroundColor(Color(hex: "#9CA3AF"))
                                }
                            }
                        }
                        .padding(.horizontal, 12)
                        .frame(height: 44)
                        .background(Color(hex: "#1F2937"))
                        .cornerRadius(9)

                        if !ssidInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            if isTillEndMode {
                                if startSSIDInt <= 0 {
                                    Text("⚠️ Enter a valid positive Start SSID number.")
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundColor(Color(hex: "#F87171"))
                                        .fixedSize(horizontal: false, vertical: true)
                                } else if startSSIDInt < QFXScraperEngine.lowestValidSSID {
                                    Text("ℹ️ Below \(QFXScraperEngine.lowestValidSSID) — will shift start to \(QFXScraperEngine.lowestValidSSID) and stop after \(maxConsecutiveEmpty) consecutive empties")
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundColor(Color(hex: "#FBBF24"))
                                        .fixedSize(horizontal: false, vertical: true)
                                } else {
                                    Text("✓ Will scan from \(startSSIDInt) upward until \(maxConsecutiveEmpty) consecutive empties")
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundColor(Color(hex: "#34D399"))
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            } else if parsedIDs.isEmpty {
                                Text("⚠️ Invalid format. Use numbers or ranges like 206000-206100.")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundColor(Color(hex: "#F87171"))
                                    .fixedSize(horizontal: false, vertical: true)
                            } else if parsedIDs.count == 1 {
                                Text("✓ Ready to scan 1 SSID: \(parsedIDs[0])")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundColor(Color(hex: "#34D399"))
                            } else {
                                Text("✓ Ready to scan \(QFXHelpers.fmtNp(parsedIDs.count)) SSIDs (\(parsedIDs.first!) → \(parsedIDs.last!))")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundColor(Color(hex: "#34D399"))
                            }
                        }
                    }
                    .padding(12)
                    .background(Color(hex: "#131926"))
                    .cornerRadius(12)

                    if isTillEndMode {
                        Stepper(value: $maxConsecutiveEmpty, in: 1...100, step: 1) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Auto-stop threshold: \(maxConsecutiveEmpty) empties")
                                    .font(.system(size: 13.5, weight: .bold))
                                    .foregroundColor(.white)
                                Text("Stops scanning after \(maxConsecutiveEmpty) empty/missing SSIDs in a row")
                                    .font(.system(size: 11))
                                    .foregroundColor(Color(hex: "#9CA3AF"))
                            }
                        }
                        .padding(12)
                        .background(Color(hex: "#131926"))
                        .cornerRadius(12)
                    }

                    Toggle(isOn: $skipCached) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Skip already-cached SSIDs")
                                .font(.system(size: 13.5, weight: .bold))
                                .foregroundColor(.white)
                            Text("Skips any ss_id that already has a saved seat layout snapshot on disk")
                                .font(.system(size: 11))
                                .foregroundColor(Color(hex: "#9CA3AF"))
                        }
                    }
                    .tint(Color(hex: "#D97706"))
                    .padding(12)
                    .background(Color(hex: "#131926"))
                    .cornerRadius(12)

                    Button {
                        isInputFocused = false
                        if isTillEndMode {
                            guard startSSIDInt > 0 else { return }
                            dismiss()
                            onStartTillEndScan?(startSSIDInt, maxConsecutiveEmpty, skipCached)
                        } else {
                            guard !parsedIDs.isEmpty else { return }
                            dismiss()
                            onStartScan(parsedIDs, skipCached)
                        }
                    } label: {
                        Text(isTillEndMode
                             ? "🎯 Start Till-End Scan from \(startSSIDInt > 0 ? String(max(startSSIDInt, QFXScraperEngine.lowestValidSSID)) : "...")"
                             : (parsedIDs.count > 1 ? "🎯 Start Range Scan (\(QFXHelpers.fmtNp(parsedIDs.count)) SSIDs)" : "🎯 Start SSID Scan"))
                            .font(.system(size: 15, weight: .bold))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 48)
                            .background((isTillEndMode ? startSSIDInt <= 0 : parsedIDs.isEmpty) ? Color(hex: "#374151") : Color(hex: "#D97706"))
                            .cornerRadius(11)
                    }
                    .disabled(isTillEndMode ? startSSIDInt <= 0 : parsedIDs.isEmpty)
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color(hex: "#0B0F17").ignoresSafeArea())
            .navigationTitle("Scan by SSID")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Color(hex: "#0B0F17"), for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cancel") {
                        isInputFocused = false
                        dismiss()
                    }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") {
                        isInputFocused = false
                    }
                    .font(.system(size: 15, weight: .bold))
                }
            }
            .onAppear {
                isInputFocused = true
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
                    Text(title)
                        .font(.system(size: 15.5, weight: .bold))
                        .foregroundColor(.white)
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

struct ScanningProgressView: View {
    @ObservedObject var scraper: QFXScraperEngine
    var onDismiss: () -> Void = {}

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(scraper.statusBanner)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(scraper.isScanning ? Color(hex: "#93C5FD") : Color(hex: "#34D399"))
                    .lineLimit(2)
                Spacer()
                if scraper.isScanning {
                    Button("Cancel") { scraper.cancelScan() }
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(.red)
                } else {
                    Button("Done") { onDismiss() }
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color(hex: "#059669"))
                        .cornerRadius(8)
                }
            }
            .padding(12)
            .background(Color(hex: "#131926"))

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(scraper.logs.enumerated()), id: \.offset) { idx, line in
                            Text(line)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundColor(Color(hex: "#D1D5DB"))
                                .id(idx)
                        }
                    }
                    .padding(12)
                }
                .onChange(of: scraper.logs.count) { _, count in
                    if count > 0 { proxy.scrollTo(count - 1, anchor: .bottom) }
                }
            }
        }
    }
}

struct GoogleDriveSyncSheet: View {
    @ObservedObject private var syncEngine = GoogleDriveSyncEngine.shared
    @AppStorage("qfx_gdrive_auto_sync_full") private var autoSyncAfterFullScan: Bool = false
    @Environment(\.dismiss) private var dismiss

    @State private var clientId: String = ""
    @State private var clientSecret: String = ""
    @State private var refreshToken: String = ""
    @State private var showCredentialsForm = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .top) {
                        Text(syncEngine.statusText)
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(Color(hex: "#34D399"))
                            .lineLimit(3)
                        Spacer()
                        if syncEngine.isSyncing && !syncEngine.etaText.isEmpty {
                            Text(syncEngine.etaText)
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .foregroundColor(Color(hex: "#FBBF24"))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color(hex: "#292014"))
                                .cornerRadius(6)
                        }
                    }
                    Text("Only new files or files whose SHA-256 content changed are uploaded to 'QFXSuite_Backup' on Google Drive.")
                        .font(.system(size: 11))
                        .foregroundColor(Color(hex: "#9CA3AF"))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(Color(hex: "#131926"))
                .cornerRadius(10)

                Toggle(isOn: $autoSyncAfterFullScan) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Auto-sync when Full Scan completes")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(.white)
                        Text("Automatically uploads new/updated files after a Full Scan finishes")
                            .font(.system(size: 10.5))
                            .foregroundColor(Color(hex: "#9CA3AF"))
                    }
                }
                .tint(Color(hex: "#0284C7"))
                .padding(12)
                .background(Color(hex: "#131926"))
                .cornerRadius(10)

                HStack(spacing: 8) {
                    if syncEngine.isSyncing {
                        Button("Stop Sync") {
                            syncEngine.cancelSync()
                        }
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(Color.red)
                        .cornerRadius(10)
                    } else {
                        Button {
                            if !syncEngine.hasCredentials {
                                showCredentialsForm = true
                            } else {
                                syncEngine.startIncrementalSync()
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Text("☁️ Sync Changed Files Now")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundColor(.white)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)

                                if let badge = LauncherView.formatLastDoneBadge(timestamp: syncEngine.lastBackupTimestamp, now: Date()) {
                                    Spacer(minLength: 4)
                                    Text(badge)
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundColor(Color.white.opacity(0.95))
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 3)
                                        .background(Color.black.opacity(0.28))
                                        .cornerRadius(6)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.7)
                                }
                            }
                            .padding(.horizontal, 12)
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                            .background(Color(hex: "#0284C7"))
                            .cornerRadius(10)
                        }
                    }

                    Button(showCredentialsForm ? "Hide Keys" : "⚙️ Keys") {
                        showCredentialsForm.toggle()
                    }
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 86, height: 44)
                    .background(Color(hex: "#374151"))
                    .cornerRadius(10)
                }

                if showCredentialsForm || !syncEngine.hasCredentials {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Google OAuth2 Credentials (Stored in iOS Keychain)")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(Color(hex: "#93C5FD"))

                        HStack(spacing: 6) {
                            TextField("OAuth Client ID", text: $clientId)
                                .font(.system(size: 12, design: .monospaced))
                                .autocorrectionDisabled()
                                .textInputAutocapitalization(.never)
                            if !clientId.isEmpty {
                                Button { clientId = "" } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundColor(Color(hex: "#9CA3AF"))
                                }
                            }
                        }
                        .padding(8)
                        .background(Color(hex: "#1F2937"))
                        .cornerRadius(7)

                        HStack(spacing: 6) {
                            SecureField("OAuth Client Secret", text: $clientSecret)
                                .font(.system(size: 12, design: .monospaced))
                            if !clientSecret.isEmpty {
                                Button { clientSecret = "" } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundColor(Color(hex: "#9CA3AF"))
                                }
                            }
                        }
                        .padding(8)
                        .background(Color(hex: "#1F2937"))
                        .cornerRadius(7)

                        HStack(spacing: 6) {
                            SecureField("OAuth Refresh Token", text: $refreshToken)
                                .font(.system(size: 12, design: .monospaced))
                            if !refreshToken.isEmpty {
                                Button { refreshToken = "" } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundColor(Color(hex: "#9CA3AF"))
                                }
                            }
                        }
                        .padding(8)
                        .background(Color(hex: "#1F2937"))
                        .cornerRadius(7)

                        HStack(spacing: 8) {
                            Button("Save Keys") {
                                syncEngine.saveCredentials(
                                    clientId: clientId,
                                    clientSecret: clientSecret,
                                    refreshToken: refreshToken
                                )
                                showCredentialsForm = false
                            }
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 36)
                            .background(Color(hex: "#059669"))
                            .cornerRadius(8)

                            Button("Reset Manifest") {
                                syncEngine.resetManifest()
                            }
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(Color(hex: "#FBBF24"))
                            .frame(maxWidth: .infinity)
                            .frame(height: 36)
                            .background(Color(hex: "#1F2937"))
                            .cornerRadius(8)
                        }
                    }
                    .padding(12)
                    .background(Color(hex: "#131926"))
                    .cornerRadius(10)
                }

                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 4) {
                            ForEach(Array(syncEngine.logs.enumerated()), id: \.offset) { idx, line in
                                Text(line)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundColor(Color(hex: "#D1D5DB"))
                                    .id(idx)
                            }
                        }
                        .padding(10)
                    }
                    .background(Color(hex: "#111827"))
                    .cornerRadius(10)
                    .onChange(of: syncEngine.logs.count) { _, count in
                        if count > 0 { proxy.scrollTo(count - 1, anchor: .bottom) }
                    }
                }
            }
            .padding(14)
            .background(Color(hex: "#0B0F17").ignoresSafeArea())
            .navigationTitle("Google Drive Sync")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear {
                clientId = syncEngine.getClientId()
                clientSecret = syncEngine.getClientSecret()
                refreshToken = syncEngine.getRefreshToken()
                if !syncEngine.hasCredentials {
                    showCredentialsForm = true
                }
            }
        }
    }
}

struct MoviePickerModalView: View {
    @Binding var selectedMovie: String
    let scopedShows: [ShowRecord]
    let allShows: [ShowRecord]
    let onSelectMovie: (_ movie: String, _ usedAllScope: Bool) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query: String = ""
    @State private var showAllCached: Bool = false
    @FocusState private var isSearchFocused: Bool

    private struct MovieOption: Identifiable {
        var id: String { title }
        let title: String
        let latestDate: String
        let firstDate: String
        let showCount: Int
        let gross: Double
    }

    var body: some View {
        let scopedOptions = buildOptions(from: scopedShows)
        let allOptions = buildOptions(from: allShows)
        let hasDifferentScopes = scopedOptions.count != allOptions.count
        let activePool = (showAllCached || !hasDifferentScopes) ? allOptions : scopedOptions
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filteredOptions = trimmed.isEmpty
            ? activePool
            : activePool.filter { $0.title.lowercased().contains(trimmed) }

        NavigationStack {
            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 13))
                        .foregroundColor(Color(hex: "#9CA3AF"))

                    TextField("Search movie name...", text: $query)
                        .font(.system(size: 14))
                        .foregroundColor(.white)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .focused($isSearchFocused)

                    if !query.isEmpty {
                        Button {
                            query = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 16))
                                .foregroundColor(Color(hex: "#9CA3AF"))
                        }
                    }
                }
                .padding(.horizontal, 12)
                .frame(height: 38)
                .background(Color(hex: "#1F2937"))
                .cornerRadius(10)

                if hasDifferentScopes {
                    Picker("Movie Scope", selection: $showAllCached) {
                        Text("Matching Filters (\(scopedOptions.count))").tag(false)
                        Text("All Cached (\(allOptions.count))").tag(true)
                    }
                    .pickerStyle(.segmented)
                }

                List {
                    Button {
                        isSearchFocused = false
                        selectedMovie = "ALL"
                        onSelectMovie("ALL", false)
                        dismiss()
                    } label: {
                        HStack {
                            Text("All Movies")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundColor(.white)
                            Spacer()
                            if selectedMovie == "ALL" {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundColor(Color(hex: "#34D399"))
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .listRowBackground(Color(hex: "#161B26"))

                    ForEach(filteredOptions) { item in
                        Button {
                            isSearchFocused = false
                            let pickedFromAll = showAllCached && hasDifferentScopes
                            selectedMovie = item.title
                            onSelectMovie(item.title, pickedFromAll)
                            dismiss()
                        } label: {
                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.title)
                                        .font(.system(size: 14, weight: .bold))
                                        .foregroundColor(.white)
                                        .multilineTextAlignment(.leading)

                                    let dateSpan = item.firstDate == item.latestDate
                                        ? item.latestDate
                                        : "\(item.firstDate) → \(item.latestDate)"
                                    Text("\(dateSpan) • \(QFXHelpers.fmtNp(item.showCount)) shows • NPR \(QFXHelpers.fmtNp(item.gross))")
                                        .font(.system(size: 11))
                                        .foregroundColor(Color(hex: "#9CA3AF"))
                                        .lineLimit(1)
                                }
                                Spacer()
                                if selectedMovie == item.title {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundColor(Color(hex: "#34D399"))
                                }
                            }
                            .padding(.vertical, 3)
                        }
                        .listRowBackground(Color(hex: "#161B26"))
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .scrollDismissesKeyboard(.interactively)
            }
            .padding(.horizontal, 14)
            .padding(.top, 8)
            .background(Color(hex: "#0B0F17").ignoresSafeArea())
            .navigationTitle("Select Movie")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") {
                        isSearchFocused = false
                        dismiss()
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
        }
    }

    private func buildOptions(from source: [ShowRecord]) -> [MovieOption] {
        let grouped = Dictionary(grouping: source) { $0.movie.trimmingCharacters(in: .whitespacesAndNewlines) }
        return grouped.compactMap { title, list -> MovieOption? in
            guard !title.isEmpty else { return nil }
            let dates = list.map(\.date).sorted()
            let gross = list.reduce(0.0) { $0 + $1.gross_npr }
            return MovieOption(
                title: title,
                latestDate: dates.last ?? "",
                firstDate: dates.first ?? "",
                showCount: list.count,
                gross: gross
            )
        }.sorted { a, b in
            if a.latestDate != b.latestDate { return a.latestDate > b.latestDate }
            if a.gross != b.gross { return a.gross > b.gross }
            return a.title < b.title
        }
    }
}

struct CalendarModalView: View {
    @Binding var selectedDate: String
    var rangeEndDate: Binding<String?>? = nil
    let cachedDates: Set<String>
    var allowAllOption: Bool = false
    var allowRangeOption: Bool = false
    @Environment(\.dismiss) private var dismiss

    @State private var displayYear: Int = Calendar.current.component(.year, from: Date())
    @State private var displayMonth: Int = Calendar.current.component(.month, from: Date())
    @State private var isRangeMode: Bool = false
    @State private var tempStart: String = ""
    @State private var tempEnd: String? = nil

    private let weekdays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]

    private var computedRangeList: [String] {
        guard !tempStart.isEmpty else { return [] }
        if let end = tempEnd, !end.isEmpty {
            return QFXScraperEngine.expandDateRange(start: tempStart, end: end)
        }
        return [tempStart]
    }

    var body: some View {
        let rangeList = computedRangeList
        let normalizedStart = rangeList.first ?? tempStart
        let normalizedEnd = rangeList.count > 1 ? rangeList.last : nil

        VStack(spacing: 10) {
            if allowRangeOption {
                Picker("Selection Mode", selection: $isRangeMode) {
                    Text("Single Date").tag(false)
                    Text("Date Range").tag(true)
                }
                .pickerStyle(.segmented)
                .onChange(of: isRangeMode) { _, enabled in
                    if enabled {
                        if tempStart.isEmpty || tempStart == "ALL" {
                            tempStart = selectedDate.count == 10 ? selectedDate : QFXHelpers.todayString()
                        }
                        tempEnd = rangeEndDate?.wrappedValue
                    } else {
                        tempEnd = nil
                    }
                }
            }

            if isRangeMode {
                HStack(spacing: 6) {
                    if let endStr = normalizedEnd {
                        Text("Range: \(normalizedStart) → \(endStr) (\(rangeList.count) days)")
                            .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                            .foregroundColor(Color(hex: "#34D399"))
                    } else if !normalizedStart.isEmpty {
                        Text("Start: \(normalizedStart) • Tap end date")
                            .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                            .foregroundColor(Color(hex: "#60A5FA"))
                    } else {
                        Text("Tap start date on calendar")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(Color(hex: "#9CA3AF"))
                    }
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color(hex: "#1F2937"))
                .cornerRadius(8)
            }

            HStack {
                Button("◀") { shiftMonth(-1) }
                    .frame(width: 38, height: 32)
                    .background(Color(hex: "#1F2937"))
                    .cornerRadius(8)
                Spacer()
                Text("\(Calendar.current.monthSymbols[displayMonth - 1]) \(String(displayYear))")
                    .font(.system(size: 16, weight: .bold))
                Spacer()
                Button("▶") { shiftMonth(1) }
                    .frame(width: 38, height: 32)
                    .background(Color(hex: "#1F2937"))
                    .cornerRadius(8)
            }

            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 7), spacing: 6) {
                ForEach(weekdays, id: \.self) { wd in
                    Text(wd)
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(Color(hex: "#9CA3AF"))
                }

                ForEach(Array(daysInMonth().enumerated()), id: \.offset) { _, day in
                    if day == 0 {
                        Color.clear.frame(height: 36)
                    } else {
                        let dStr = String(format: "%04d-%02d-%02d", displayYear, displayMonth, day)
                        let isCached = cachedDates.contains(dStr)
                        let isToday = dStr == QFXHelpers.todayString()

                        let isEndpoint: Bool = {
                            if isRangeMode {
                                return dStr == normalizedStart || dStr == normalizedEnd
                            }
                            return dStr == selectedDate
                        }()

                        let isInMiddle: Bool = {
                            guard isRangeMode, let endStr = normalizedEnd else { return false }
                            return dStr > normalizedStart && dStr < endStr
                        }()

                        let cellBg: Color = {
                            if isEndpoint { return Color(hex: "#2563EB") }
                            if isInMiddle { return Color(hex: "#1D4ED8").opacity(0.55) }
                            if isCached { return Color(hex: "#065F46") }
                            return Color(hex: "#1F2937")
                        }()

                        Button {
                            if isRangeMode {
                                handleRangeTap(dStr)
                            } else {
                                rangeEndDate?.wrappedValue = nil
                                selectedDate = dStr
                                dismiss()
                            }
                        } label: {
                            Text(isCached ? "\(day)•" : "\(day)")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity)
                                .frame(height: 36)
                                .background(cellBg)
                                .cornerRadius(7)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7)
                                        .stroke(isToday ? Color(hex: "#60A5FA") : Color.clear, lineWidth: 2)
                                )
                        }
                    }
                }
            }

            Text("Blue: Selected • Green dot: Cached data • Ring: Today")
                .font(.system(size: 11))
                .foregroundColor(Color(hex: "#9CA3AF"))

            HStack(spacing: 8) {
                if isRangeMode {
                    Button(rangeList.count > 1 ? "Apply Range (\(rangeList.count)d)" : "Apply Date") {
                        let finalStart = normalizedStart.isEmpty ? QFXHelpers.todayString() : normalizedStart
                        selectedDate = finalStart
                        rangeEndDate?.wrappedValue = (normalizedEnd != nil && normalizedEnd != finalStart) ? normalizedEnd : nil
                        dismiss()
                    }
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 36)
                    .background(Color(hex: "#2563EB"))
                    .cornerRadius(8)
                } else {
                    if allowAllOption {
                        Button("All Dates") {
                            rangeEndDate?.wrappedValue = nil
                            selectedDate = "ALL"
                            dismiss()
                        }
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 36)
                        .background(selectedDate == "ALL" ? Color(hex: "#2563EB") : Color(hex: "#374151"))
                        .cornerRadius(8)
                    }

                    Button("Today") {
                        rangeEndDate?.wrappedValue = nil
                        selectedDate = QFXHelpers.todayString()
                        dismiss()
                    }
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 36)
                    .background(Color(hex: "#059669"))
                    .cornerRadius(8)
                }

                Button("Close") { dismiss() }
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(Color(hex: "#D1D5DB"))
                    .frame(width: 76, height: 36)
                    .background(Color(hex: "#1F2937"))
                    .cornerRadius(8)
            }
        }
        .padding(16)
        .background(Color(hex: "#131926").ignoresSafeArea())
        .onAppear {
            if allowRangeOption, let existingEnd = rangeEndDate?.wrappedValue, !existingEnd.isEmpty {
                isRangeMode = true
                tempStart = selectedDate.count == 10 ? selectedDate : QFXHelpers.todayString()
                tempEnd = existingEnd
            } else {
                isRangeMode = false
                tempStart = selectedDate.count == 10 ? selectedDate : QFXHelpers.todayString()
                tempEnd = nil
            }

            let anchorDate = (selectedDate == "ALL" || selectedDate.isEmpty)
                ? (cachedDates.sorted(by: >).first ?? QFXHelpers.todayString())
                : selectedDate
            let parts = anchorDate.split(separator: "-")
            if parts.count == 3, let y = Int(parts[0]), let m = Int(parts[1]) {
                displayYear = y
                displayMonth = m
            }
        }
    }

    private func handleRangeTap(_ dStr: String) {
        if tempStart.isEmpty || tempEnd != nil {
            tempStart = dStr
            tempEnd = nil
        } else if dStr == tempStart {
            tempEnd = nil
        } else {
            tempEnd = dStr
        }
    }

    private func shiftMonth(_ delta: Int) {
        displayMonth += delta
        if displayMonth < 1 { displayMonth = 12; displayYear -= 1 }
        if displayMonth > 12 { displayMonth = 1; displayYear += 1 }
    }

    private func daysInMonth() -> [Int] {
        var comps = DateComponents()
        comps.year = displayYear
        comps.month = displayMonth
        comps.day = 1
        let cal = Calendar.current
        guard let firstDate = cal.date(from: comps),
              let range = cal.range(of: .day, in: .month, for: firstDate) else { return [] }
        let weekday = cal.component(.weekday, from: firstDate)
        return Array(repeating: 0, count: weekday - 1) + Array(range)
    }
}

// MARK: - UIKit Document Pickers (Folders + Multi-File Import)
struct FolderDocumentPicker: UIViewControllerRepresentable {
    let onPick: ([URL]) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
        picker.allowsMultipleSelection = true
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: ([URL]) -> Void
        init(onPick: @escaping ([URL]) -> Void) { self.onPick = onPick }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            onPick(urls)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            onPick([])
        }
    }
}

struct ArchiveFilesDocumentPicker: UIViewControllerRepresentable {
    let onPick: ([URL]) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let types: [UTType] = [.zip, .json, .item]
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.allowsMultipleSelection = true
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: ([URL]) -> Void
        init(onPick: @escaping ([URL]) -> Void) { self.onPick = onPick }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            onPick(urls)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            onPick([])
        }
    }
}

struct CopyDocumentPicker: UIViewControllerRepresentable {
    let onPick: ([URL]) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let types: [UTType] = [.json, .zip, .commaSeparatedText, .plainText, .item]
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.allowsMultipleSelection = true
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: ([URL]) -> Void
        init(onPick: @escaping ([URL]) -> Void) { self.onPick = onPick }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            onPick(urls)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            onPick([])
        }
    }
}