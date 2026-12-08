import Foundation

/// UI strings from `Bundle.main`'s `Localizable.strings` and `Localizable.stringsdict` (copied into the bundle by
/// tools/make-app.sh). LocalizationTests scans the app sources for the keys of all three functions; keep keys
/// literal at the call site.
enum L10n {
    /// Tests bind a language folder of `Support/` here to check exact texts; the app always reads `Bundle.main`.
    @TaskLocal static var bundle: Bundle = .main

    static func string(_ key: String) -> String {
        NSLocalizedString(key, bundle: bundle, comment: "")
    }

    static func format(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: string(key), locale: .current, arguments: arguments)
    }

    /// A counted string; the stringsdict entry picks the plural form for `count`. Further arguments start at
    /// position 2, for a form that shows the count formatted (`%2$@ tokens`).
    static func plural(_ key: String, _ count: Int, _ arguments: CVarArg...) -> String {
        String(format: NSLocalizedString(key, bundle: bundle, comment: ""), locale: .current, arguments: [count] + arguments)
    }
}
