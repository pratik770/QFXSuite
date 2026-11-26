import SwiftUI

struct LauncherView: View {
    @Binding var targetDate: String
    let cachedShowCount: Int
    let cachedDateCount: Int
    let onOpenCalendar: () -> Void
    let onOptimizedScan: () -> Void
    let onFullScan: () -> Void
    let onOpenDashboard: () -> Void
    let onOpenAnalytics: () -> Void
    let onImportFiles: () -> Void
    let onImportFolder: () -> Void
    let onOpenInFilesApp: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Spacer(minLength: 14)
                Text("🎬 QFX Box Office Suite")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundColor(Color(hex: "#F9FAFB"))

                Text("Select target date via calendar, run scan, or open dashboard & analytics")
                    .font(.system(size: 13))
                    .foregroundColor(Color(hex: "#9CA3AF"))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)

                HStack(spacing: 10) {
                    Text("Target Date:")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(Color(hex: "#D1D5DB"))

                    TextField("YYYY-MM-DD", text: $targetDate)
                        .font(.system(size: 15, weight: .bold, design: .monospaced))
                        .foregroundColor(.white)
                        .multilineTextAlignment(.center)
                        .padding(.vertical, 8)
                        .background(Color(hex: "#1F2937"))
                        .cornerRadius(8)

                    Button(action: onOpenCalendar) {
                        Text("📅")
                            .font(.system(size: 18))
                            .frame(width: 44, height: 38)
                            .background(Color(hex: "#2563EB"))
                            .cornerRadius(8)
                    }
                }
                .padding(12)
                .background(Color(hex: "#131926"))
                .cornerRadius(12)

                ActionCardButton(
                    title: "⚡ Run Optimized Scan",
                    subtitle: "Skips cached finished shows (30m+ old) & fetches active/upcoming shows fast",
                    color: Color(hex: "#059669"),
                    action: onOptimizedScan
                )

                ActionCardButton(
                    title: "🔍 Run Full Scan",
                    subtitle: "Re-fetches all QFX shows, channels & seat plans from scratch for Target Date",
                    color: Color(hex: "#0F766E"),
                    action: onFullScan
                )

                ActionCardButton(
                    title: "📊 QFX Dashboard (\(QFXHelpers.fmtNp(cachedShowCount)) cached)",
                    subtitle: "Browse cached box office reports, channels & tap shows for live/cached seat map",
                    color: Color(hex: "#2563EB"),
                    action: onOpenDashboard
                )

                ActionCardButton(
                    title: "📈 QFX Analytics (\(cachedDateCount) days)",
                    subtitle: "Multi-day trends, calendar heatmap, BO vs Online split, Cinema & City rankings",
                    color: Color(hex: "#7C3AED"),
                    action: onOpenAnalytics
                )

                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        Button(action: onImportFiles) {
                            Text("📄 Pick JSON/CSV")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity)
                                .frame(height: 44)
                                .background(Color(hex: "#374151"))
                                .cornerRadius(10)
                        }

                        Button(action: onImportFolder) {
                            Text("🌐 Import URL")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity)
                                .frame(height: 44)
                                .background(Color(hex: "#374151"))
                                .cornerRadius(10)
                        }
                    }

                    Button(action: onOpenInFilesApp) {
                        Text("📂 Copy Folders via Files App (On My iPhone → QFXSuite)")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(Color(hex: "#93C5FD"))
                            .frame(maxWidth: .infinity)
                            .frame(height: 42)
                            .background(Color(hex: "#1E293B"))
                            .cornerRadius(10)
                    }
                }

                Spacer(minLength: 14)
            }
            .padding(.horizontal, 20)
            .frame(maxWidth: 480)
        }
    }
}

struct ActionCardButton: View {
    let title: String
    let subtitle: String
    let color: Color
    let action: () -> Void

    var body: some View {
        VStack(spacing: 5) {
            Button(action: action) {
                Text(title)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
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

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(scraper.statusBanner)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(Color(hex: "#93C5FD"))
                    .lineLimit(1)
                Spacer()
                Button("Cancel") { scraper.cancelScan() }
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(.red)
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

struct CalendarModalView: View {
    @Binding var selectedDate: String
    let cachedDates: Set<String>
    var allowAllOption: Bool = false
    @Environment(\.dismiss) private var dismiss

    @State private var displayYear: Int = Calendar.current.component(.year, from: Date())
    @State private var displayMonth: Int = Calendar.current.component(.month, from: Date())
    private let weekdays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]

    var body: some View {
        VStack(spacing: 12) {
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
                        let isSel = dStr == selectedDate
                        let isCached = cachedDates.contains(dStr)
                        let isToday = dStr == QFXHelpers.todayString()

                        Button {
                            selectedDate = dStr
                            dismiss()
                        } label: {
                            Text(isCached ? "\(day)•" : "\(day)")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity)
                                .frame(height: 36)
                                .background(isSel ? Color(hex: "#2563EB") : (isCached ? Color(hex: "#065F46") : Color(hex: "#1F2937")))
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
                if allowAllOption {
                    Button("All Dates") {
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
                    selectedDate = QFXHelpers.todayString()
                    dismiss()
                }
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 36)
                .background(Color(hex: "#059669"))
                .cornerRadius(8)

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