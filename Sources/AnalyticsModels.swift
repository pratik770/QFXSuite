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

struct AnalyticsDaySummary {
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