import Foundation

enum BrowserMappingDefaults {
    case g10s, xiaomi, googleTVG10, t1

    var profiles: [String: ApplicationButtonProfile] {
        [
            PresetApplication.chrome.bundleIdentifier: profile(name: "Chrome"),
            PresetApplication.safari.bundleIdentifier: profile(name: "Safari"),
        ]
    }

    private func profile(name: String) -> ApplicationButtonProfile {
        if self == .googleTVG10 {
            var profile = GoogleRemoteShared.defaultBrowserApplicationProfile(name: name)
            let bookmark = CustomKeyboardShortcut(keyCode: 2, modifierFlags: [.command], keyLabel: "D")
            profile.setAction(.init(action: .customShortcut, shortcut: bookmark), for: .bookmark, trigger: .singleClick)
            return profile
        }

        var profile = ApplicationButtonProfile(name: name)
        // T1 shares its direction and OK reports with the rear keyboard.
        if self == .t1 {
            profile.setAction(.init(action: .previousTab, shortcut: nil), for: .menu, trigger: .doubleClick)
            profile.setAction(.init(action: .nextTab, shortcut: nil), for: .menu, trigger: .longPress)
            return profile
        }

        profile.setAction(.init(action: .scrollUp, shortcut: nil), for: .up, trigger: .singleClick)
        profile.setAction(.init(action: .scrollDown, shortcut: nil), for: .down, trigger: .singleClick)
        for button in [RemoteButton.left, .right] {
            profile.setAction(.init(action: .directPassthrough, shortcut: nil), for: button, trigger: .singleClick)
        }
        if self == .xiaomi {
            profile.setAction(.init(action: .previousTab, shortcut: nil), for: .menu, trigger: .longPress)
            profile.setAction(.init(action: .nextTab, shortcut: nil), for: .tv, trigger: .longPress)
        }
        return profile
    }
}
