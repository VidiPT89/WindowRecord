import Foundation
import Observation

enum AppLanguage: String, CaseIterable, Identifiable {
    case portuguese = "pt-PT"
    case english = "en"

    var id: String { rawValue }
    var locale: Locale { Locale(identifier: rawValue) }

    /// Always written in its own language, so it can be found whatever the current one is.
    var displayName: String {
        switch self {
        case .english: "English"
        case .portuguese: "Português (PT-PT)"
        }
    }

    static var systemDefault: AppLanguage {
        Locale.preferredLanguages.first?.lowercased().hasPrefix("pt") == true ? .portuguese : .english
    }
}

/// Holds the language chosen in Settings and applies it to the whole app at once, without a restart
/// and independently of the system language.
@MainActor @Observable
final class LanguageManager {
    static let shared = LanguageManager()
    private static let key = "language"

    var language: AppLanguage {
        didSet {
            guard language != oldValue else { return }
            bundle = Self.bundle(for: language)
            AppEnvironment.defaults.set(language.rawValue, forKey: Self.key)
            // Menus and panels that belong to macOS follow this on the next launch.
            if !AppEnvironment.isScratch { UserDefaults.standard.set([language.rawValue], forKey: "AppleLanguages") }
        }
    }

    private(set) var bundle: Bundle

    private init() {
        let stored = AppEnvironment.forcedLanguage ?? AppEnvironment.defaults.string(forKey: Self.key)
        let initial = stored.flatMap(AppLanguage.init(rawValue:)) ?? (AppEnvironment.isTesting ? .english : .systemDefault)
        language = initial
        bundle = Self.bundle(for: initial)
    }

    private static func bundle(for language: AppLanguage) -> Bundle {
        Bundle.main.path(forResource: language.rawValue, ofType: "lproj").flatMap(Bundle.init(path:)) ?? .main
    }

    var locale: Locale { language.locale }

    func text(_ key: String) -> String { bundle.localizedString(forKey: key, value: key, table: nil) }
}

/// The text for `key` in the chosen language. Views that call it are redrawn when the language changes.
@MainActor
func L(_ key: String, _ arguments: CVarArg...) -> String {
    let manager = LanguageManager.shared
    let format = manager.text(key)
    guard !arguments.isEmpty else { return format }
    return String(format: format, locale: manager.locale, arguments: arguments)
}

/// Numbers, sizes and dates written the way the chosen language expects.
@MainActor
enum Fmt {
    static var locale: Locale { LanguageManager.shared.locale }

    static func bytes(_ value: Int64) -> String { value.formatted(.byteCount(style: .file).locale(locale)) }

    static func dateTime(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(locale))
    }

    static func percent(_ value: Double) -> String { value.formatted(.percent.precision(.fractionLength(0)).locale(locale)) }

    static func number(_ value: Double, digits: Int = 1) -> String { value.formatted(.number.precision(.fractionLength(0...digits)).locale(locale)) }

    /// "1:05", or "1:02:09" past an hour.
    static func clock(_ seconds: Double, tenths: Bool = false) -> String {
        let total = max(0, seconds)
        let whole = Int(total)
        let hours = whole / 3600, minutes = whole / 60 % 60, rest = whole % 60
        var text = hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%d:%02d", minutes, rest)
        if tenths { text += "." + String(Int((total - Double(whole)) * 10)) }
        return text
    }

    /// For VoiceOver: "1 minute, 5 seconds".
    static func spoken(_ seconds: Double) -> String {
        Duration.seconds(seconds.rounded()).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide).locale(locale))
    }

    static func recordings(_ count: Int) -> String { count == 1 ? L("1 recording") : L("%lld recordings", count) }
}
