import Foundation

/// Looks up English UI copy in the bundled Simplified Chinese table.
/// Metric matching still uses the original English labels; only display text goes through here.
enum L10n {
    private static let table = "Localizable"

    /// App bundle only — tests and `swift run` have no zh-Hans table, so copy stays English.
    private static let zhBundle: Bundle = {
        if let path = Bundle.main.path(forResource: "zh-Hans", ofType: "lproj"),
           let bundle = Bundle(path: path) {
            return bundle
        }
        return .main
    }()

    /// Translate an English source string. Missing keys fall back to the original English.
    static func t(_ key: String) -> String {
        guard !key.isEmpty else { return key }
        return zhBundle.localizedString(forKey: key, value: key, table: table)
    }

    static func format(_ key: String, _ args: CVarArg...) -> String {
        String(format: t(key), locale: Locale(identifier: "zh_CN"), arguments: args)
    }
}
