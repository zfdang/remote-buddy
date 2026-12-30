import Foundation

enum GoogleRemoteShared {
    static let defaultSafariBundleID = PresetApplication.safari.bundleIdentifier
    static let defaultChromeBundleID = PresetApplication.chrome.bundleIdentifier

    static func defaultBrowserApplicationProfile(
        name: String
    ) -> ApplicationButtonProfile {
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
            for: .ok,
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
            ConfiguredButtonAction(action: .previousTab, shortcut: nil),
            for: .youtube,
            trigger: .singleClick
        )
        profile.setAction(
            ConfiguredButtonAction(action: .commandRefresh, shortcut: nil),
            for: .youtube,
            trigger: .longPress
        )
        profile.setAction(
            ConfiguredButtonAction(action: .nextTab, shortcut: nil),
            for: .netflix,
            trigger: .singleClick
        )
        profile.setAction(
            ConfiguredButtonAction(action: .commandClose, shortcut: nil),
            for: .netflix,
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
        profile: RemoteDeviceProfile,
        voiceAutoStopDuration: VoiceAutoStopDuration
    ) -> ConnectionDeviceUsageGuide {
        let voiceMode = profile.effectiveVoiceButtonMode
        let isStreamer = profile.model == .googleStreamerVoiceRemote
        let summaryKey = isStreamer ? "connection.device_guide.summary.streamer" : "connection.device_guide.summary.google"
        let minuteText = String(voiceAutoStopDuration.minutes)
        var items = [
            ConnectionDeviceUsageItem(
                symbol: isStreamer ? "star.fill" : "record.circle.fill",
                tint: .blue,
                titleKey: isStreamer ? "connection.device_guide.streamer.star.title" : "connection.device_guide.g9n9n.led.title",
                detailKey: isStreamer ? "connection.device_guide.streamer.star.detail" : "connection.device_guide.g9n9n.led.detail"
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
            summaryKey: voiceMode == .smartToggle ? summaryKey + "_smart" : summaryKey,
            badgeKey: nil,
            badgeSymbol: nil,
            badgeTint: .blue,
            items: items
        )
    }
}
