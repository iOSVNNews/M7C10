// From 3105 (YangJiii/3105, helpers/Localization.swift), GPL-3.0.
// M7C10 changes: the strings live in the M7C3105 table (WQ Files owns
// Localizable.strings), the language follows WQ Files' language setting,
// a key missing in Vietnamese falls back to English, and the kernel-exploit
// status text is gone.

import SwiftUI

enum AppLanguage: String, CaseIterable, Identifiable {
    case english = "en"
    case vietnamese = "vi"
    case simplifiedChinese = "zh-Hans"

    static let table = "M7C3105"

    var id: String { rawValue }
    var locale: Locale { Locale(identifier: rawValue) }

    var displayName: String {
        switch self {
        case .english: return "English"
        case .vietnamese: return "Tiếng Việt"
        case .simplifiedChinese: return "简体中文"
        }
    }

    /// The language WQ Files shows its own screens in: Vietnamese and
    /// Chinese when WQ Files uses them, English otherwise.
    static var current: AppLanguage {
        AppLanguage(rawValue: m7c_language_code()) ?? .english
    }

    func text(_ key: String) -> String {
        let missing = "\u{1}m7c-missing\u{1}"
        let value = localizedBundle.localizedString(forKey: key, value: missing, table: Self.table)
        if value != missing { return value }
        if self != .english {
            let english = AppLanguage.english.localizedBundle
                .localizedString(forKey: key, value: missing, table: Self.table)
            if english != missing { return english }
        }
        return key
    }

    func text(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: text(key), locale: locale, arguments: arguments)
    }

    private var localizedBundle: Bundle {
        guard let path = Bundle.main.path(forResource: rawValue, ofType: "lproj"),
              let bundle = Bundle(path: path) else {
            return .main
        }
        return bundle
    }
}

private struct AppLanguageEnvironmentKey: EnvironmentKey {
    static let defaultValue = AppLanguage.english
}

extension EnvironmentValues {
    var appLanguage: AppLanguage {
        get { self[AppLanguageEnvironmentKey.self] }
        set { self[AppLanguageEnvironmentKey.self] = newValue }
    }
}
