import Foundation
import SwiftUI

struct ZeroGrossRepairReport: Equatable {
    var scannedDates: Int = 0
    var repairedDates: Int = 0
    var repairedShows: Int = 0
    var missingLayouts: Int = 0
    var zeroPriceLayouts: Int = 0
    var searchedPath: String = ""

    var summaryText: String {
        """
        Scanned \(scannedDates) date(s)
        Fixed \(repairedShows) show(s) across \(repairedDates) date(s)
        Missing layouts: \(missingLayouts)
        Zero-price layouts: \(zeroPriceLayouts)
        \(scannedDates == 0 ? "\nPath checked: \(searchedPath)" : "")
        """
    }
}

extension QFXStorage {
    @MainActor
    func repairZeroGrossFromCachedLayouts(
        onProgress: ((String) -> Void)? = nil
    ) async -> ZeroGrossRepairReport {
        var report = ZeroGrossRepairReport()
        let fm = FileManager.default

        // Safe dummy filename guarantees deletingLastPathComponent() stays INSIDE state/
        let stateDir = exportURL(category: "state", filename: "_placeholder.json")
            .deletingLastPathComponent()
        let rootDir = stateDir.deletingLastPathComponent()
        report.searchedPath = stateDir.path

        var targetFiles: [URL] = []

        if let directFiles = try? fm.contentsOfDirectory(at: stateDir, includingPropertiesForKeys: nil) {
            targetFiles = directFiles.filter {
                $0.lastPathComponent.hasPrefix("qfxb_state_") && $0.pathExtension == "json"
            }
        }

        // Fallback: recursively search rootDir if state/ came back empty
        if targetFiles.isEmpty,
           let enumerator = fm.enumerator(at: rootDir, includingPropertiesForKeys: nil) {
            for case let url as URL in enumerator {
                if url.lastPathComponent.hasPrefix("qfxb_state_") && url.pathExtension == "json" {
                    targetFiles.append(url)
                }
            }
            if let firstFound = targetFiles.first {
                report.searchedPath = firstFound.deletingLastPathComponent().path
            }
        }

        targetFiles.sort { $0.lastPathComponent < $1.lastPathComponent }

        var anyChanged = false

        for (idx, fileURL) in targetFiles.enumerated() {
            let fname = fileURL.lastPathComponent
            let dateStr = fname
                .replacingOccurrences(of: "qfxb_state_", with: "")
                .replacingOccurrences(of: ".json", with: "")
            guard dateStr.count == 10 else { continue }

            report.scannedDates += 1
            onProgress?("Checking \(dateStr) (\(idx + 1)/\(targetFiles.count))...")

            var dayDict = loadDailyState(date: dateStr)
            let layoutPaths = indexSeatLayoutIDs(for: dateStr)
            var dateModified = false

            for (sidKey, var show) in dayDict {
                guard show.sold > 0 && show.gross_npr == 0 else { continue }

                guard let layoutURL = layoutPaths[sidKey],
                      let data = try? Data(contentsOf: layoutURL),
                      let seats = extractSeatItems(from: data),
                      !seats.isEmpty else {
                    report.missingLayouts += 1
                    continue
                }

                var soldSeats = 0, boSold = 0, onlSold = 0, otherSold = 0
                var gross = 0.0, net = 0.0, boGross = 0.0, onlGross = 0.0
                var chCounts: [String: Int] = [:]
                var chGross: [String: Double] = [:]

                for seat in seats where seat.sold {
                    soldSeats += 1
                    gross += seat.price
                    net += seat.net

                    let label = seat.channel.isEmpty ? "UNKNOWN" : seat.channel
                    chCounts[label, default: 0] += 1
                    chGross[label, default: 0] += seat.price

                    if seat.group == "BOXOFFICE" {
                        boSold += 1
                        boGross += seat.price
                    } else if seat.group == "ONLINE" {
                        onlSold += 1
                        onlGross += seat.price
                    } else {
                        otherSold += 1
                    }
                }

                if soldSeats == 0 || gross <= 0 {
                    report.zeroPriceLayouts += 1
                    continue
                }

                show.capacity = seats.count
                show.sold = soldSeats
                show.gross_npr = (gross * 100).rounded() / 100
                show.net_npr = (net * 100).rounded() / 100
                show.boxoffice_sold = boSold
                show.online_sold = onlSold
                show.other_sold = otherSold
                show.boxoffice_gross = (boGross * 100).rounded() / 100
                show.online_gross = (onlGross * 100).rounded() / 100
                show.channel_counts = chCounts
                show.channel_gross = chGross
                show.channel_breakdown = QFXHelpers.formatChannelBreakdown(chCounts)
                show.occupancy_pct = show.capacity > 0
                    ? (Double(show.sold) / Double(show.capacity) * 1000).rounded() / 10
                    : 0

                dayDict[sidKey] = normalizeShowRecord(show)
                dateModified = true
                report.repairedShows += 1
            }

            if dateModified {
                try? atomicWriteJSON(dayDict, to: fileURL)
                regenerateDailyCSVs(targetDate: dateStr, showsDict: dayDict)
                report.repairedDates += 1
                anyChanged = true
            }
        }

        if anyChanged {
            onProgress?("Rebuilding SQLite index...")
            invalidateLocalIndex()
            await refreshCache(force: true)
        }

        onProgress?("Done!")
        return report
    }

    private func extractSeatItems(from data: Data) -> [SeatItem]? {
        let decoder = JSONDecoder()

        if let arr = try? decoder.decode([SeatItem].self, from: data) {
            return arr
        }

        if let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            for key in ["snapshot", "seats", "layout", "Records"] {
                if let sub = dict[key],
                   let subData = try? JSONSerialization.data(withJSONObject: sub),
                   let arr = try? decoder.decode([SeatItem].self, from: subData) {
                    return arr
                }
            }
        }

        return nil
    }
}

struct ZeroGrossRepairButton: View {
    @State private var isRunning = false
    @State private var progressText = ""
    @State private var report: ZeroGrossRepairReport? = nil
    @State private var showAlert = false

    var body: some View {
        Button {
            guard !isRunning else { return }
            isRunning = true
            progressText = "Starting..."
            Task {
                let result = await QFXStorage.shared.repairZeroGrossFromCachedLayouts { msg in
                    progressText = msg
                }
                report = result
                isRunning = false
                showAlert = true
            }
        } label: {
            HStack(spacing: 8) {
                if isRunning {
                    ProgressView()
                        .tint(.white)
                        .scaleEffect(0.85)
                } else {
                    Image(systemName: "wrench.and.screwdriver.fill")
                }
                Text(isRunning ? progressText : "Repair NPR 0 Gross (Offline)")
                    .font(.system(size: 13.5, weight: .bold))
            }
            .foregroundColor(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .background(isRunning ? Color(hex: "#374151") : Color(hex: "#D97706"))
            .cornerRadius(10)
        }
        .disabled(isRunning)
        .alert("Offline Repair Complete", isPresented: $showAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(report?.summaryText ?? "Done.")
        }
    }
}