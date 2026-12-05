import Foundation

/// Display strings for the session header; each field is nil when the snapshot lacks its value.
public struct HeaderMetrics: Equatable, Sendable {
    public let tokens: String?
    public let cost: String?
    public let fiveHourPercent: String?
    public let fiveHourReset: String?
    public let sevenDayPercent: String?
    public let sevenDayReset: String?
}

extension HeaderMetrics {
    public init(snapshot: StatusLineSnapshot, locale: Locale, timeZone: TimeZone, now: Date) {
        tokens = snapshot.totalTokens.map(Self.tokens)
        cost = snapshot.totalCostUSD.map(Self.cost)
        fiveHourPercent = snapshot.fiveHour.map { Self.percent($0.usedPercentage, locale: locale) }
        fiveHourReset = snapshot.fiveHour.map { Self.resetTime($0.resetsAt, now: now, locale: locale, timeZone: timeZone) }
        sevenDayPercent = snapshot.sevenDay.map { Self.percent($0.usedPercentage, locale: locale) }
        sevenDayReset = snapshot.sevenDay.map { Self.resetTime($0.resetsAt, now: now, locale: locale, timeZone: timeZone) }
    }

    /// `950`, `184k`, `1.2M`: one decimal below 10 units, whole units above.
    public static func tokens(_ count: Int) -> String {
        guard count >= 1000 else { return String(count) }
        let thousands = compact(Double(count) / 1_000)
        if thousands.value < 1000 { return thousands.text + "k" }
        return compact(Double(count) / 1_000_000).text + "M"
    }

    /// The description round trip keeps `2.405` from rounding down as its binary double would.
    public static func cost(_ usd: Double) -> String {
        var exact = Decimal(string: String(describing: usd), locale: Locale(identifier: "en_US_POSIX")) ?? Decimal(usd)
        var rounded = Decimal()
        NSDecimalRound(&rounded, &exact, 2, .plain)
        let cents = NSDecimalNumber(decimal: rounded * 100).int64Value
        let sign = cents < 0 ? "-" : ""
        let magnitude = cents.magnitude
        let fraction = magnitude % 100
        return "\u{2248} \(sign)$\(magnitude / 100).\(fraction < 10 ? "0" : "")\(fraction)"
    }

    public static func percent(_ value: Double, locale: Locale) -> String {
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .percent
        formatter.maximumFractionDigits = 0
        return formatter.string(from: NSNumber(value: value / 100)) ?? "\(Int(value.rounded()))%"
    }

    /// `HH:mm` on the same local day as `now`, otherwise the abbreviated weekday plus time.
    public static func resetTime(_ date: Date, now: Date, locale: Locale, timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.calendar = calendar
        if calendar.isDate(date, inSameDayAs: now) {
            formatter.dateFormat = "HH:mm"
        } else {
            formatter.setLocalizedDateFormatFromTemplate("EEEHHmm")
        }
        return formatter.string(from: date)
    }

    private static func compact(_ value: Double) -> (value: Double, text: String) {
        let tenths = (value * 10).rounded() / 10
        if tenths < 10 {
            let text = String(format: "%.1f", tenths)
            return (tenths, text.hasSuffix(".0") ? String(text.dropLast(2)) : text)
        }
        let whole = value.rounded()
        return (whole, String(Int(whole)))
    }
}
