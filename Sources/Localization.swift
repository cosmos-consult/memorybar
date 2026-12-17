import Foundation

enum L10n {
    private static let bundle: Bundle = {
        #if SWIFT_PACKAGE
        .module
        #else
        .main
        #endif
    }()

    static func text(_ key: String) -> String {
        bundle.localizedString(forKey: key, value: nil, table: nil)
    }

    static func format(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: text(key), locale: Locale.current, arguments: arguments)
    }
}
