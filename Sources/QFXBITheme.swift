import SwiftUI

enum QFXBITheme {
    // Adaptive surfaces (Apple Stocks / Linear aesthetic)
    static let canvas = Color(uiColor: UIColor { trait in
        trait.userInterfaceStyle == .dark ? UIColor(red: 0.043, green: 0.059, blue: 0.090, alpha: 1) : UIColor.systemGroupedBackground
    })
    static let surface = Color(uiColor: UIColor { trait in
        trait.userInterfaceStyle == .dark ? UIColor(red: 0.075, green: 0.098, blue: 0.149, alpha: 1) : UIColor.secondarySystemGroupedBackground
    })
    static let surfaceElevated = Color(uiColor: UIColor { trait in
        trait.userInterfaceStyle == .dark ? UIColor(red: 0.102, green: 0.133, blue: 0.200, alpha: 1) : UIColor.tertiarySystemGroupedBackground
    })
    static let hairline = Color(uiColor: UIColor { trait in
        trait.userInterfaceStyle == .dark ? UIColor(white: 1.0, alpha: 0.08) : UIColor(white: 0.0, alpha: 0.08)
    })

    // Typography & semantic accents
    static let positive = Color(red: 0.20, green: 0.83, blue: 0.60) // Emerald
    static let accent = Color(red: 0.23, green: 0.51, blue: 0.96)   // TradingView Blue
    static let warning = Color(red: 0.96, green: 0.62, blue: 0.04)  // Amber
    static let negative = Color(red: 0.94, green: 0.27, blue: 0.27) // Rose/Red
    static let muted = Color.secondary

    static func fmtNPR(_ value: Double, compact: Bool = false) -> String {
        if compact {
            let absVal = abs(value)
            if absVal >= 10_000_000 { return String(format: "NPR %.2fCr", value / 10_000_000) }
            if absVal >= 100_000 { return String(format: "NPR %.2fL", value / 100_000) }
            if absVal >= 1_000 { return String(format: "NPR %.1fK", value / 1_000) }
            return "NPR \(Int(value.rounded()))"
        }
        return "NPR \(QFXHelpers.fmtNp(value))"
    }

    static func fmtInt(_ value: Int) -> String {
        QFXHelpers.fmtNp(value)
    }

    static func fmtPct(_ value: Double) -> String {
        String(format: "%.1f%%", value)
    }

    static func heatColor(occupancy: Double) -> Color {
        let clamped = min(max(occupancy, 0), 100) / 100.0
        if clamped <= 0.01 { return surfaceElevated }
        if clamped < 0.25 { return accent.opacity(0.22 + clamped) }
        if clamped < 0.55 { return accent.opacity(0.55 + (clamped - 0.25)) }
        if clamped < 0.80 { return positive.opacity(0.65) }
        return positive
    }
}

struct BIKPICard: View {
    let title: String
    let value: String
    var subtitle: String? = nil
    var accentColor: Color = .primary
    var badge: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Text(title.uppercased())
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundColor(QFXBITheme.muted)
                    .lineLimit(1)
                Spacer(minLength: 2)
                if let badge {
                    Text(badge)
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundColor(QFXBITheme.warning)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(QFXBITheme.warning.opacity(0.15))
                        .cornerRadius(4)
                }
            }

            Text(value)
                .font(.system(size: 17, weight: .bold, design: .monospaced))
                .foregroundColor(accentColor)
                .minimumScaleFactor(0.75)
                .lineLimit(1)

            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.system(size: 10.5))
                    .foregroundColor(QFXBITheme.muted)
                    .lineLimit(1)
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(QFXBITheme.surface)
        .overlay(
            RoundedRectangle(cornerRadius: 11)
                .stroke(QFXBITheme.hairline, lineWidth: 1)
        )
        .cornerRadius(11)
    }
}

struct BISectionCard<Content: View>: View {
    let title: String
    var subtitle: String? = nil
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 14, weight: .bold))
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundColor(QFXBITheme.muted)
                }
            }
            content
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(QFXBITheme.surface)
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(QFXBITheme.hairline, lineWidth: 1)
        )
        .cornerRadius(12)
    }
}