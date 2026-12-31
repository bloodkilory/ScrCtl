import Foundation

/// Lightweight bilingual localization helper backed by standard `.lproj/Localizable.strings`
/// bundles (`en` default + `zh-Hans` Simplified Chinese). Automatically follows macOS system
/// and per-app language preferences (`-AppleLanguages`).
public enum L10n {
    private static let lock = NSLock()
    private nonisolated(unsafe) static var _overrideLanguage: String?

    /// Optional runtime override (`"en"` or `"zh-Hans"`) used by unit tests and previews.
    public static var overrideLanguage: String? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _overrideLanguage
        }
        set {
            lock.lock()
            _overrideLanguage = newValue
            lock.unlock()
        }
    }

    public static var activeLocale: Locale {
        if let lang = overrideLanguage {
            return Locale(identifier: lang)
        }
        return Locale.autoupdatingCurrent
    }

    private static var activeBundle: Bundle {
        if let lang = overrideLanguage,
           let path = Bundle.main.path(forResource: lang, ofType: "lproj"),
           let bundle = Bundle(path: path) {
            return bundle
        }
        return Bundle.main
    }

    public static func tr(_ key: String) -> String {
        activeBundle.localizedString(forKey: key, value: nil, table: "Localizable")
    }

    public static func tr(_ key: String, _ args: CVarArg...) -> String {
        let format = activeBundle.localizedString(forKey: key, value: nil, table: "Localizable")
        return String(format: format, locale: Locale.current, arguments: args)
    }
}
