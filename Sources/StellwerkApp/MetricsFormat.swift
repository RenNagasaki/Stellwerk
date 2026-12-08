import Foundation
import StellwerkCore

/// Numbers and times of the session header, the rows and the limit card; digits, separators, the currency
/// position and the 12 or 24 hour clock follow `locale`.
enum MetricsFormat {
    /// `950`, `184k`, `1.2M`: one decimal below 10 units, whole units above; the suffixes stay.
    static func tokens(_ count: Int, locale: Locale) -> String {
        guard count >= 1000 else { return number(Double(count), fractionDigits: 0, locale: locale) }
        let thousands = compact(Double(count) / 1_000)
        if thousands < 1000 { return text(thousands, locale: locale) + "k" }
        return text(compact(Double(count) / 1_000_000), locale: locale) + "M"
    }

    /// The description round trip keeps `2.405` from rounding down as its binary double would.
    static func cost(_ usd: Double, locale: Locale) -> String {
        var exact = Decimal(string: String(describing: usd), locale: Locale(identifier: "en_US_POSIX")) ?? Decimal(usd)
        var rounded = Decimal()
        NSDecimalRound(&rounded, &exact, 2, .plain)
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .currency
        formatter.currencyCode = "USD"
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        let amount = formatter.string(from: NSDecimalNumber(decimal: rounded)) ?? "\(rounded)"
        return "\u{2248} " + amount
    }

    static func percent(_ value: Double, locale: Locale) -> String {
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .percent
        formatter.maximumFractionDigits = 0
        return formatter.string(from: NSNumber(value: value / 100)) ?? "\(Int(value.rounded()))%"
    }

    /// The short time on the same day as `now` in `timeZone`, otherwise the abbreviated weekday plus time.
    static func resetTime(_ date: Date, now: Date, locale: Locale, timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        calendar.locale = locale
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.calendar = calendar
        if calendar.isDate(date, inSameDayAs: now) {
            formatter.dateStyle = .none
            formatter.timeStyle = .short
        } else {
            formatter.setLocalizedDateFormatFromTemplate("EEEjmm")
        }
        return formatter.string(from: date)
    }

    private static func compact(_ value: Double) -> Double {
        let tenths = (value * 10).rounded() / 10
        return tenths < 10 ? tenths : value.rounded()
    }

    private static func text(_ value: Double, locale: Locale) -> String {
        number(value, fractionDigits: value < 10 ? 1 : 0, locale: locale)
    }

    private static func number(_ value: Double, fractionDigits: Int, locale: Locale) -> String {
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = fractionDigits
        formatter.roundingMode = .halfUp
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }
}
