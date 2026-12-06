import Foundation

/// UI strings from `Bundle.main`'s `Localizable.strings` and `Localizable.stringsdict` (copied into the bundle by
/// tools/make-app.sh). LocalizationTests scans the app sources for the keys of all three functions; keep keys
/// literal at the call site.
enum L10n {
    static func string(_ key: String) -> String {
        NSLocalizedString(key, bundle: .main, comment: "")
    }

    static func format(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: string(key), locale: .current, arguments: arguments)
    }

    /// A counted string; the stringsdict entry picks the plural form for `count`.
    static func plural(_ key: String, _ count: Int) -> String {
        String.localizedStringWithFormat(NSLocalizedString(key, bundle: .main, comment: ""), count)
    }
}
