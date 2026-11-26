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

struct AnalyticsStatEntry: Identifiable {
    var id: String { key }
    let key: String
    let gross: Double
    let net: Double
    let sold: Int
    let cap: Int
    let bo: Int
    let onl: Int
    let shows: Int
    let occ: Double
}

struct AnalyticsDaySummary: Identifiable {
    var id: String { date }
    let date: String
    let gross: Double
    let net: Double
    let sold: Int
    let cap: Int
    let bo: Int
    let onl: Int
    let shows: Int

    var occupancy: Double {
        cap > 0 ? (Double(sold) / Double(cap)) * 100.0 : 0.0
    }
}

enum AnalyticsAggregator {
    static func aggregate(
        shows: [ShowRecord],
        by keyPath: KeyPath<ShowRecord, String>,
        sortBy metric: AnalyticsSortMetric
    ) -> [AnalyticsStatEntry] {
        let grouped = Dictionary(grouping: shows) { item -> String in
            let raw = item[keyPath: keyPath].trimmingCharacters(in: .whitespacesAndNewlines)
            return raw.isEmpty ? "Unknown" : raw
        }
        return buildEntries(from: grouped, sortBy: metric)
    }

    static func aggregateCinemas(
        shows: [ShowRecord],
        sortBy metric: AnalyticsSortMetric
    ) -> [AnalyticsStatEntry] {
        let grouped = Dictionary(grouping: shows) { item -> String in
            let cinema = item.cinema.trimmingCharacters(in: .whitespacesAndNewlines)
            let city = item.city.trimmingCharacters(in: .whitespacesAndNewlines)
            return "\(cinema.isEmpty ? "Unknown" : cinema) (\(city.isEmpty ? "Unknown" : city))"
        }
        return buildEntries(from: grouped, sortBy: metric)
    }

    static func dailySummaries(shows: [ShowRecord]) -> [String: AnalyticsDaySummary] {
        let grouped = Dictionary(grouping: shows, by: \.date)
        var result: [String: AnalyticsDaySummary] = [:]
        for (date, list) in grouped where !date.isEmpty {
            result[date] = AnalyticsDaySummary(
                date: date,
                gross: list.reduce(0.0) { $0 + $1.gross_npr },
                net: list.reduce(0.0) { $0 + $1.net_npr },
                sold: list.reduce(0) { $0 + $1.sold },
                cap: list.reduce(0) { $0 + $1.capacity },
                bo: list.reduce(0) { $0 + $1.boxoffice_sold },
                onl: list.reduce(0) { $0 + $1.online_sold },
                shows: list.count
            )
        }
        return result
    }

    static func sortedDailyList(shows: [ShowRecord]) -> [AnalyticsDaySummary] {
        dailySummaries(shows: shows).values.sorted { $0.date < $1.date }
    }

    private static func buildEntries(
        from grouped: [String: [ShowRecord]],
        sortBy metric: AnalyticsSortMetric
    ) -> [AnalyticsStatEntry] {
        return grouped.map { key, list in
            let gross = list.reduce(0.0) { $0 + $1.gross_npr }
            let net = list.reduce(0.0) { $0 + $1.net_npr }
            let sold = list.reduce(0) { $0 + $1.sold }
            let cap = list.reduce(0) { $0 + $1.capacity }
            let bo = list.reduce(0) { $0 + $1.boxoffice_sold }
            let onl = list.reduce(0) { $0 + $1.online_sold }
            let occ = cap > 0 ? (Double(sold) / Double(cap)) * 100.0 : 0.0
            return AnalyticsStatEntry(
                key: key,
                gross: gross,
                net: net,
                sold: sold,
                cap: cap,
                bo: bo,
                onl: onl,
                shows: list.count,
                occ: occ
            )
        }.sorted { a, b in
            switch metric {
            case .gross:
                return a.gross != b.gross ? a.gross > b.gross : a.sold > b.sold
            case .sold:
                return a.sold != b.sold ? a.sold > b.sold : a.gross > b.gross
            case .occupancy:
                return a.occ != b.occ ? a.occ > b.occ : a.gross > b.gross
            }
        }
    }
}

/// Native multi-day visual bar / stacked BO vs ONL chart matching QFXAnalytics TrendChartView
struct TrendChartView: View {
    let days: [AnalyticsDaySummary]
    var stackedChannels: Bool = false

    var body: some View {
        let visibleDays = Array(days.suffix(14))
        let maxGross = max(1.0, visibleDays.map(\.gross).max() ?? 1.0)
        let maxTix = max(1, visibleDays.map { max($0.sold, $0.bo + $0.onl) }.max() ?? 1)

        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(stackedChannels ? "📊 Daily BO vs Online Ticket Trend" : "📈 Daily Gross Trend (Last \(visibleDays.count) Active Days)")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(Color(hex: "#93C5FD"))
                Spacer()
                if stackedChannels {
                    HStack(spacing: 8) {
                        Label("BO", systemImage: "circle.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(Color(hex: "#F59E0B"))
                        Label("ONL", systemImage: "circle.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(Color(hex: "#10B981"))
                    }
                }
            }

            if visibleDays.isEmpty {
                Text("No multi-day trend points available.")
                    .font(.system(size: 11))
                    .foregroundColor(Color(hex: "#9CA3AF"))
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .bottom, spacing: 8) {
                        ForEach(visibleDays) { d in
                            VStack(spacing: 4) {
                                if stackedChannels {
                                    let tot = max(1, d.bo + d.onl)
                                    let barH = max(8.0, (Double(tot) / Double(maxTix)) * 84.0)
                                    let boRatio = Double(d.bo) / Double(tot)
                                    let boH = barH * boRatio
                                    let onlH = max(0.0, barH - boH)

                                    Text("\(QFXHelpers.fmtNp(d.sold))")
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundColor(Color(hex: "#D1D5DB"))

                                    VStack(spacing: 1) {
                                        RoundedRectangle(cornerRadius: 3)
                                            .fill(Color(hex: "#10B981"))
                                            .frame(width: 22, height: CGFloat(onlH))
                                        RoundedRectangle(cornerRadius: 3)
                                            .fill(Color(hex: "#F59E0B"))
                                            .frame(width: 22, height: CGFloat(boH))
                                    }
                                } else {
                                    let barH = max(8.0, (d.gross / maxGross) * 84.0)
                                    Text(compactK(d.gross))
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundColor(Color(hex: "#34D399"))

                                    RoundedRectangle(cornerRadius: 4)
                                        .fill(LinearGradient(
                                            colors: [Color(hex: "#8B5CF6"), Color(hex: "#3B82F6")],
                                            startPoint: .top,
                                            endPoint: .bottom
                                        ))
                                        .frame(width: 22, height: CGFloat(barH))
                                }

                                Text(String(d.date.suffix(5)))
                                    .font(.system(size: 9, design: .monospaced))
                                    .foregroundColor(Color(hex: "#9CA3AF"))
                            }
                        }
                    }
                    .padding(.top, 4)
                }
            }
        }
        .padding(12)
        .background(Color(hex: "#131926"))
        .cornerRadius(12)
    }

    private func compactK(_ val: Double) -> String {
        if val >= 100_000 {
            return String(format: "%.1fL", val / 100_000.0)
        } else if val >= 1_000 {
            return String(format: "%.0fk", val / 1_000.0)
        }
        return "\(Int(val.rounded()))"
    }
}