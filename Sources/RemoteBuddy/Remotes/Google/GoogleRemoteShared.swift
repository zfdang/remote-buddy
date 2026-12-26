import Foundation

enum GoogleRemoteShared {
    static let defaultSafariBundleID = PresetApplication.safari.bundleIdentifier
    static let defaultChromeBundleID = PresetApplication.chrome.bundleIdentifier

    static func defaultBrowserApplicationProfile(name: String) -> ApplicationButtonProfile {
        var profile = ApplicationButtonProfile(name: name)
        profile.setAction(
            ConfiguredButtonAction(action: .scrollUp, shortcut: nil),
            for: .up,
            trigger: .singleClick
        )
        profile.setAction(
            ConfiguredButtonAction(action: .scrollDown, shortcut: nil),
            for: .down,
            trigger: .singleClick
        )
        profile.setAction(
            ConfiguredButtonAction(action: .directPassthrough, shortcut: nil),
            for: .left,
            trigger: .singleClick
        )
        profile.setAction(
            ConfiguredButtonAction(action: .directPassthrough, shortcut: nil),
            for: .right,
            trigger: .singleClick
        )
        profile.setAction(
            ConfiguredButtonAction(action: .commandRefresh, shortcut: nil),
            for: .youtube,
            trigger: .singleClick
        )
        profile.setAction(
            ConfiguredButtonAction(action: .nextTab, shortcut: nil),
            for: .netflix,
            trigger: .singleClick
        )
        // Power keeps the device default: short press deletes, holding repeats.
        profile.setAction(
            ConfiguredButtonAction(action: .deleteBackward, shortcut: nil),
            for: .power,
            trigger: .singleClick
        )
        profile.setAction(
            ConfiguredButtonAction(action: .repeatSingleClick, shortcut: nil),
            for: .power,
            trigger: .longPress
        )
        // Input keeps the device's play/pause click; holding it closes the tab.
        profile.setAction(
            ConfiguredButtonAction(action: .commandClose, shortcut: nil),
            for: .input,
            trigger: .longPress
        )
        return profile
    }

    static var defaultSafariApplicationProfile: ApplicationButtonProfile {
        defaultBrowserApplicationProfile(name: "Safari")
    }

    static var defaultChromeApplicationProfile: ApplicationButtonProfile {
        defaultBrowserApplicationProfile(name: "Chrome")
    }

    static var defaultApplicationProfiles: [String: ApplicationButtonProfile] {
        [
            defaultSafariBundleID: defaultSafariApplicationProfile,
            defaultChromeBundleID: defaultChromeApplicationProfile,
        ]
    }

    static func usageGuide(
        voiceMode: RemoteVoiceButtonMode,
        voiceAutoStopDuration: VoiceAutoStopDuration
    ) -> ConnectionDeviceUsageGuide {
        let minuteText = String(voiceAutoStopDuration.minutes)
        var items = [
            ConnectionDeviceUsageItem(
                symbol: "record.circle.fill",
                tint: .blue,
                titleKey: "connection.device_guide.g9n9n.led.title",
                detailKey: "connection.device_guide.g9n9n.led.detail"
            ),
            ConnectionDeviceUsageItem(
                symbol: "timer",
                tint: .green,
                titleKey: "connection.device_guide.g9n9n.limit.title",
                titleArguments: [minuteText],
                detailKey: "connection.device_guide.g9n9n.limit.detail",
                detailArguments: [minuteText]
            ),
        ]
        if voiceMode == .smartToggle {
            items.append(
                ConnectionDeviceUsageItem(
                    symbol: "hand.raised.fill",
                    tint: .orange,
                    titleKey: "connection.device_guide.g9n9n.other_key_stops.title",
                    detailKey: "connection.device_guide.g9n9n.other_key_stops.detail"
                )
            )
        }
        return ConnectionDeviceUsageGuide(
            badgeKey: nil,
            badgeSymbol: nil,
            badgeTint: .blue,
            items: items
        )
    }
}
