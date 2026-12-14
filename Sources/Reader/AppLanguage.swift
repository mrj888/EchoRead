import Foundation

public enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case system
    case zhHans
    case en

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .system: return L10n.isEnglish ? "Follow System" : "跟随系统"
        case .zhHans: return "简体中文"
        case .en: return "English"
        }
    }
}

public enum L10n {
    private static let key = "echoread.language"

    public static var currentPreference: AppLanguage {
        AppLanguage(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .system
    }

    public static var isEnglish: Bool {
        switch currentPreference {
        case .en: return true
        case .zhHans: return false
        case .system:
            let preferred = Locale.preferredLanguages.first?.lowercased() ?? "zh"
            return !preferred.hasPrefix("zh")
        }
    }

    public static func t(_ zh: String, _ en: String) -> String {
        isEnglish ? en : zh
    }
}
