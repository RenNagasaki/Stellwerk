import Foundation

/// UI strings from `Bundle.main`'s `Localizable.strings` (copied into the bundle by tools/make-app.sh).
/// LocalizationTests scans the app sources for the keys of both functions; keep keys literal at the call site.
enum L10n {
    static func string(_ key: String) -> String {
        NSLocalizedString(key, bundle: .main, comment: "")
    }

    static func format(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: string(key), locale: .current, arguments: arguments)
    }
}
