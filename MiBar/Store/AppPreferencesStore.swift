import AppKit
import Foundation
import Observation

/// 应用界面语言偏好（跟随系统 / 简体中文 / English）。
nonisolated enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case system
    case simplifiedChinese = "zh-Hans"
    case english = "en"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return String(localized: "跟随系统")
        case .simplifiedChinese: return String(localized: "简体中文")
        case .english: return "English"
        }
    }

    /// 写入 UserDefaults 的 AppleLanguages 值；nil 表示跟随系统。
    var appleLanguages: [String]? {
        switch self {
        case .system: return nil
        case .simplifiedChinese: return ["zh-Hans"]
        case .english: return ["en"]
        }
    }
}

/// 应用外观偏好（跟随系统 / 浅色 / 深色）。
nonisolated enum AppAppearance: String, CaseIterable, Identifiable, Sendable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return String(localized: "跟随系统")
        case .light: return String(localized: "浅色")
        case .dark: return String(localized: "深色")
        }
    }

    var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}

/// 后台状态同步间隔（正常状态）。失败后仍会退避到 15/30 秒，避免设备不可达时持续请求。
nonisolated enum BackgroundSyncInterval: Int, CaseIterable, Identifiable, Sendable {
    case responsive = 2
    case balanced = 5
    case powerSaving = 15

    var id: Int { rawValue }

    var seconds: TimeInterval { TimeInterval(rawValue) }

    var title: String {
        switch self {
        case .responsive: return String(localized: "实时 · 2 秒")
        case .balanced: return String(localized: "标准 · 5 秒")
        case .powerSaving: return String(localized: "省电 · 15 秒")
        }
    }
}

/// 应用级通用偏好存储：语言、外观与后台同步节奏。立即持久化并在可生效时应用到 AppKit。
@MainActor
@Observable
final class AppPreferencesStore {
    static let shared = AppPreferencesStore()

    private enum Keys {
        static let language = "appLanguagePreference"
        static let appearance = "appAppearancePreference"
        static let backgroundSyncInterval = "backgroundSyncIntervalPreference"
    }

    private(set) var language: AppLanguage
    private(set) var appearance: AppAppearance
    private(set) var backgroundSyncInterval: BackgroundSyncInterval
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        language = defaults.string(forKey: Keys.language).flatMap(AppLanguage.init(rawValue:)) ?? .system
        appearance = defaults.string(forKey: Keys.appearance).flatMap(AppAppearance.init(rawValue:)) ?? .system
        backgroundSyncInterval = defaults.string(forKey: Keys.backgroundSyncInterval)
            .flatMap(Int.init)
            .flatMap(BackgroundSyncInterval.init(rawValue:)) ?? .balanced
    }

    func setLanguage(_ value: AppLanguage) {
        language = value
        defaults.set(value.rawValue, forKey: Keys.language)
        applyLanguage()
    }

    func setAppearance(_ value: AppAppearance) {
        appearance = value
        defaults.set(value.rawValue, forKey: Keys.appearance)
        applyAppearance()
    }

    func setBackgroundSyncInterval(_ value: BackgroundSyncInterval) {
        backgroundSyncInterval = value
        defaults.set(value.rawValue, forKey: Keys.backgroundSyncInterval)
    }

    /// 启动时应用语言与外观偏好。
    func applyAll() {
        applyLanguage()
        applyAppearance()
    }

    func applyLanguage() {
        if let languages = language.appleLanguages {
            defaults.set(languages, forKey: "AppleLanguages")
        } else {
            defaults.removeObject(forKey: "AppleLanguages")
        }
    }

    func applyAppearance() {
        NSApp?.appearance = appearance.nsAppearance
    }

    /// 重启应用使语言切换生效。
    func relaunch() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        let appURL = Bundle.main.bundleURL
        NSWorkspace.shared.openApplication(at: appURL, configuration: configuration) { _, _ in }
        DispatchQueue.main.async {
            NSApp?.terminate(nil)
        }
    }
}
