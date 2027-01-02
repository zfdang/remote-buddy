import Foundation

enum AppLinks {
    static let githubRepository = URL(
        string: "https://github.com/zfdang/remote-buddy"
    )!
    static let githubReleases = URL(string: "https://github.com/zfdang/remote-buddy/releases")!
    static let githubReleasesLatest = URL(string: "https://github.com/zfdang/remote-buddy/releases/latest")!
    static let chineseDownloads = URL(string: "https://remote.zfdang.com/downloads/")!
    static let englishDownloads = URL(string: "https://remote.zfdang.com/downloads/index.en.html")!

    static func downloads(for locale: Locale) -> URL {
        locale.identifier.lowercased().hasPrefix("zh") ? chineseDownloads : englishDownloads
    }
    static let chineseWebsite = URL(string: "https://remote.zfdang.com/")!
    static let englishWebsite = URL(
        string: "https://remote.zfdang.com/index.en.html"
    )!
    static let feedback = URL(
        string: "https://github.com/zfdang/remote-buddy/issues"
    )!
    static let doubaoInputMethod = URL(
        string: "https://shurufa.doubao.com/"
    )!
    static let chatterflyWebsite = URL(string: "https://chatterfly.tencent.com/")!
    static let bageshuoWebsite = URL(string: "https://bug.youdao.com/")!
    static let voiceBuddyChineseWebsite = URL(string: "https://myvoicebuddy.com/")!
    static let voiceBuddyEnglishWebsite = URL(
        string: "https://myvoicebuddy.com/en.html"
    )!

    static func g9n9nCompatibilityGuide(for locale: Locale) -> URL {
        URL(string: locale.identifier.lowercased().hasPrefix("zh")
            ? "https://remote.zfdang.com/g9n9n-compatibility.html"
            : "https://remote.zfdang.com/g9n9n-compatibility_en.html")!
    }

    enum FAQItem: String, CaseIterable {
        case supportedRemotes = "supported-remotes"
        case microphoneSelectionComparison = "microphone-selection-comparison"
        case supportedInputMethods = "supported-input-methods"
        case inputToolHoldVsTap = "input-tool-hold-vs-tap"
        case temporaryVoiceShortcut = "temporary-voice-shortcut"
        case chatterflyMultiMode = "chatterfly-multi-mode"
        case chooseVoiceShortcut = "choose-voice-shortcut"
        case globalVoiceShortcut = "global-voice-shortcut"
        case buttonMappingActions = "button-mapping-actions"
        case perAppMapping = "per-app-mapping"
        case directPassthrough = "direct-passthrough"
        case shortcutWheel = "shortcut-wheel"
        case scrollTarget = "scroll-target"
        case commonPhrases = "common-phrases"
        case shortcutHIDMode = "shortcut-hid-mode"
        case appIntegrationsOverview = "app-integrations-overview"
        case appNativeVoiceMode = "app-native-voice-mode"
        case customIntegrations = "custom-integrations"
    }

    private static func faqSection(_ anchor: String, for locale: Locale) -> URL {
        let base = locale.identifier.lowercased().hasPrefix("zh")
            ? "https://remote.zfdang.com/faq.html"
            : "https://remote.zfdang.com/faq_en.html"
        return URL(string: "\(base)#\(anchor)")!
    }

    static func faq(_ item: FAQItem, for locale: Locale) -> URL {
        faqSection(item.rawValue, for: locale)
    }

    static func inputMethodsFAQ(for locale: Locale) -> URL {
        faqSection("input-methods", for: locale)
    }

    static func hardwareFAQ(for locale: Locale) -> URL {
        faqSection("hardware", for: locale)
    }

    static func permissionsFAQ(for locale: Locale) -> URL {
        faqSection("permissions-microphone", for: locale)
    }

    static func buttonMappingFAQ(for locale: Locale) -> URL {
        faqSection("button-mapping", for: locale)
    }

    static func shortcutHIDModeFAQ(for locale: Locale) -> URL {
        faqSection("shortcut-hid-mode", for: locale)
    }

    static func applicationIntegrationFAQ(for locale: Locale) -> URL {
        faqSection("integrations", for: locale)
    }

    static func website(for locale: Locale) -> URL {
        locale.identifier.lowercased().hasPrefix("zh")
            ? chineseWebsite
            : englishWebsite
    }

    static func voiceBuddyWebsite(for locale: Locale) -> URL {
        locale.identifier.lowercased().hasPrefix("zh")
            ? voiceBuddyChineseWebsite
            : voiceBuddyEnglishWebsite
    }
}
