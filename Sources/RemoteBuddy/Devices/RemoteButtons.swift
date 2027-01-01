import AppKit
import Foundation
import IOKit.hidsystem

enum DirectPassthroughKey: UInt16, CaseIterable, Identifiable, Equatable, Hashable {
    case space = 49
    case returnKey = 36
    case escape = 53
    case deleteBackward = 51
    case tab = 48
    case arrowUp = 126
    case arrowDown = 125
    case arrowLeft = 123
    case arrowRight = 124
    case pageUp = 116
    case pageDown = 121

    var id: UInt16 { rawValue }
    var keyCode: CGKeyCode { rawValue }

    @MainActor
    func symbol(using localization: LocalizationStore) -> String {
        switch self {
        case .arrowUp: return "↑"
        case .arrowDown: return "↓"
        case .arrowLeft: return "←"
        case .arrowRight: return "→"
        case .space: return ButtonAction.space.displayName(using: localization)
        case .returnKey: return "Return"
        case .escape: return "Esc"
        case .deleteBackward: return ButtonAction.deleteBackward.displayName(using: localization)
        case .tab: return "Tab"
        case .pageUp: return "Page Up"
        case .pageDown: return "Page Down"
        }
    }

    @MainActor
    func targetLabel(using localization: LocalizationStore) -> String {
        switch self {
        case .arrowUp: return "\(ButtonAction.arrowUp.displayName(using: localization)) ↑"
        case .arrowDown: return "\(ButtonAction.arrowDown.displayName(using: localization)) ↓"
        case .arrowLeft: return "\(ButtonAction.arrowLeft.displayName(using: localization)) ←"
        case .arrowRight: return "\(ButtonAction.arrowRight.displayName(using: localization)) →"
        case .space: return ButtonAction.space.displayName(using: localization)
        case .returnKey: return localization.text("keyboard.key.return")
        case .escape: return localization.text("keyboard.key.escape")
        case .deleteBackward: return "\(ButtonAction.deleteBackward.displayName(using: localization)) ⌫"
        case .tab: return localization.text("keyboard.key.tab")
        case .pageUp: return localization.text("keyboard.key.page_up")
        case .pageDown: return localization.text("keyboard.key.page_down")
        }
    }

    @MainActor
    func pickerOptionLabel(using localization: LocalizationStore) -> String {
        "\(symbol(using: localization)) (key code \(rawValue))"
    }
}

enum RemoteButton: String, CaseIterable, Codable, Identifiable {
    case power
    case up
    case left
    case ok
    case right
    case down
    case back
    case volumeUp = "volume_up"
    case home
    case volumeDown = "volume_down"
    case menu
    case tv
    case playPause = "play_pause"
    case mute
    /// Chromecast / Google TV 遥控器专有按键。这些键在小米遥控器上不存在，因此不进 `xiaomiCases`。
    case youtube
    case netflix
    case input
    /// Google TV Streamer Voice Remote (GY3LE) 右下角可自定义星号键（★）。
    case star
    /// G10S Pro BT 翻页与删除键。
    case pageUp = "page_up"
    case pageDown = "page_down"
    case delete = "delete"
    /// Google TV G10 Reference Remote (0957:0006) 专有按键。
    case bookmark
    case settings
    case channelUp = "channel_up"
    case channelDown = "channel_down"
    case primeVideo = "prime_video"
    case googlePlay = "google_play"

    /// Buttons physically present on the Xiaomi RC001/RC003 layout.
    static let xiaomiCases: [RemoteButton] = [
        .power, .up, .left, .ok, .right, .down, .back,
        .volumeUp, .home, .volumeDown, .menu, .tv,
    ]

    static let directionButtons: Set<RemoteButton> = [.up, .down, .left, .right]
    static let directPassthroughButtons: Set<RemoteButton> = [.up, .down, .left, .right, .ok]

    var isDirectional: Bool {
        Self.directionButtons.contains(self)
    }

    var supportsDirectPassthrough: Bool {
        Self.directPassthroughButtons.contains(self)
    }

    var directionKeyCode: CGKeyCode? {
        switch self {
        case .up: return 126
        case .down: return 125
        case .left: return 123
        case .right: return 124
        default: return nil
        }
    }

    var directPassthroughKeyCode: CGKeyCode? {
        if let directionKeyCode { return directionKeyCode }
        return self == .ok ? 49 : nil
    }

    var defaultDirectPassthroughKey: DirectPassthroughKey? {
        directPassthroughKeyCode.flatMap(DirectPassthroughKey.init(rawValue:))
    }

    func resolvedDirectPassthroughKey(for configured: ConfiguredButtonAction? = nil) -> DirectPassthroughKey? {
        guard supportsDirectPassthrough else { return nil }
        if let code = configured?.passthroughKeyCode, let key = DirectPassthroughKey(rawValue: code) {
            return key
        }
        return defaultDirectPassthroughKey
    }

    func resolvedDirectPassthroughKeyCode(for configured: ConfiguredButtonAction? = nil) -> CGKeyCode? {
        resolvedDirectPassthroughKey(for: configured)?.keyCode
    }

    @MainActor
    func directPassthroughKeySymbol(
        using localization: LocalizationStore,
        configured: ConfiguredButtonAction? = nil
    ) -> String? {
        resolvedDirectPassthroughKey(for: configured)?.symbol(using: localization)
    }

    @MainActor
    func directPassthroughBadgeLabel(
        using localization: LocalizationStore,
        configured: ConfiguredButtonAction? = nil
    ) -> String? {
        guard let key = resolvedDirectPassthroughKey(for: configured) else { return nil }
        return "\(key.symbol(using: localization)) · key code \(key.keyCode)"
    }

    @MainActor
    func directPassthroughTargetLabel(
        using localization: LocalizationStore,
        configured: ConfiguredButtonAction? = nil
    ) -> String? {
        resolvedDirectPassthroughKey(for: configured)?.targetLabel(using: localization)
    }

    @MainActor
    func directPassthroughSummary(
        using localization: LocalizationStore,
        configured: ConfiguredButtonAction? = nil,
        detailed: Bool
    ) -> String {
        if detailed, let badge = directPassthroughBadgeLabel(using: localization, configured: configured) {
            return "\(localization.text("action.direct_passthrough")) (\(badge))"
        }
        if let symbol = directPassthroughKeySymbol(using: localization, configured: configured) {
            return "\(symbol) \(localization.text("action.direct_passthrough.tag"))"
        }
        return localization.text("action.direct_passthrough")
    }

    @MainActor
    func directPassthroughHelpText(
        using localization: LocalizationStore,
        configured: ConfiguredButtonAction? = nil
    ) -> String {
        guard let resolvedKey = resolvedDirectPassthroughKey(for: configured) else {
            return localization.text("action.direct_passthrough.help")
        }
        if self == .ok && resolvedKey == .space {
            return String(
                format: localization.text("action.direct_passthrough.help.ok_space"),
                locale: localization.locale,
                Int(resolvedKey.keyCode)
            )
        }
        return String(
            format: localization.text("action.direct_passthrough.help.directional"),
            locale: localization.locale,
            resolvedKey.targetLabel(using: localization),
            Int(resolvedKey.keyCode)
        )
    }

    @MainActor
    func directPassthroughActiveNote(
        using localization: LocalizationStore,
        configured: ConfiguredButtonAction? = nil
    ) -> String {
        guard let resolvedKey = resolvedDirectPassthroughKey(for: configured) else {
            return localization.text("button_mapping.direct_passthrough.active_note")
        }
        return String(
            format: localization.text("button_mapping.direct_passthrough.active_note.with_key"),
            locale: localization.locale,
            resolvedKey.targetLabel(using: localization),
            Int(resolvedKey.keyCode)
        )
    }

    var id: String { rawValue }

    var hidUsage: UInt16 {
        switch self {
        case .power: return 0x66
        case .up: return 0x52
        case .left: return 0x50
        case .ok: return 0x28
        case .right: return 0x4F
        case .down: return 0x51
        case .back: return 0xF1
        case .volumeUp: return 0x80
        case .home: return 0x4A
        case .volumeDown: return 0x81
        case .menu: return 0x65
        case .tv: return 0x35
        // Reserved values: decoded by non-Xiaomi remote adapters, never by Xiaomi discovery.
        case .playPause: return 0x1000
        case .mute: return 0x1001
        // Reserved values: decoded by the Chromecast adapter's own HID channel
        // (usage 0x0E/0x0F/0x11 in that remote's report), never by Xiaomi discovery.
        case .youtube: return 0x1002
        case .netflix: return 0x1003
        case .input: return 0x1004
        case .star: return 0x1005
        // Reserved values: decoded by the G10S Pro BT adapter, never by Xiaomi discovery.
        case .pageUp: return 0x1006
        case .pageDown: return 0x1007
        case .delete: return 0x1008
        // Reserved values: decoded by the Google TV G10 adapter, never by Xiaomi discovery.
        case .bookmark: return 0x1009
        case .settings: return 0x100A
        case .channelUp: return 0x100B
        case .channelDown: return 0x100C
        case .primeVideo: return 0x100D
        case .googlePlay: return 0x100E
        }
    }

    @MainActor
    func shortLabel(using localization: LocalizationStore) -> String {
        switch self {
        case .power: return localization.text("remote.button.short.power")
        case .up: return localization.text("remote.button.short.up")
        case .left: return localization.text("remote.button.short.left")
        case .ok: return "OK"
        case .right: return localization.text("remote.button.short.right")
        case .down: return localization.text("remote.button.short.down")
        case .back: return localization.text("remote.button.short.back")
        case .volumeUp: return "+"
        case .home: return localization.text("remote.button.short.home")
        case .volumeDown: return "−"
        case .menu: return localization.text("remote.button.short.menu")
        case .tv: return "TV"
        case .playPause: return localization.text("remote.button.short.play_pause")
        case .mute: return localization.text("remote.button.short.mute")
        case .youtube: return "YouTube"
        case .netflix: return "NETFLIX"
        case .input: return localization.text("remote.button.short.input")
        case .star: return localization.text("remote.button.short.star")
        case .pageUp: return localization.text("remote.button.short.page_up")
        case .pageDown: return localization.text("remote.button.short.page_down")
        case .delete: return localization.text("remote.button.short.delete")
        case .bookmark: return localization.text("remote.button.short.bookmark")
        case .settings: return localization.text("remote.button.short.settings")
        case .channelUp: return localization.text("remote.button.short.channel_up")
        case .channelDown: return localization.text("remote.button.short.channel_down")
        case .primeVideo: return "Prime Video"
        case .googlePlay: return "Google Play"
        }
    }

    @MainActor
    func displayName(using localization: LocalizationStore) -> String {
        switch self {
        case .power: return localization.text("remote.button.full.power")
        case .up: return localization.text("remote.button.full.up")
        case .left: return localization.text("remote.button.full.left")
        case .ok: return localization.text("remote.button.full.ok")
        case .right: return localization.text("remote.button.full.right")
        case .down: return localization.text("remote.button.full.down")
        case .back: return localization.text("remote.button.full.back")
        case .volumeUp: return localization.text("remote.button.full.volume_up")
        case .home: return localization.text("remote.button.full.home")
        case .volumeDown: return localization.text("remote.button.full.volume_down")
        case .menu: return localization.text("remote.button.full.menu")
        case .tv: return localization.text("remote.button.full.tv")
        case .playPause: return localization.text("remote.button.full.play_pause")
        case .mute: return localization.text("remote.button.full.mute")
        case .youtube: return localization.text("remote.button.full.youtube")
        case .netflix: return localization.text("remote.button.full.netflix")
        case .input: return localization.text("remote.button.full.input")
        case .star: return localization.text("remote.button.full.star")
        case .pageUp: return localization.text("remote.button.full.page_up")
        case .pageDown: return localization.text("remote.button.full.page_down")
        case .delete: return localization.text("remote.button.full.delete")
        case .bookmark: return localization.text("remote.button.full.bookmark")
        case .settings: return localization.text("remote.button.full.settings")
        case .channelUp: return localization.text("remote.button.full.channel_up")
        case .channelDown: return localization.text("remote.button.full.channel_down")
        case .primeVideo: return localization.text("remote.button.full.prime_video")
        case .googlePlay: return localization.text("remote.button.full.google_play")
        }
    }

    static let usageMap = Dictionary(
        uniqueKeysWithValues: (xiaomiCases + [
            .playPause, .mute, .youtube, .netflix, .input, .star,
            .pageUp, .pageDown, .delete,
            .bookmark, .settings, .channelUp, .channelDown, .primeVideo, .googlePlay,
        ]).map { ($0.hidUsage, $0) }
    )

    static func buttons(for usages: Set<UInt16>) -> Set<RemoteButton> {
        Set(usages.compactMap { usageMap[$0] })
    }

    var nativeEvent: RemoteNativeEvent? {
        switch self {
        case .ok: return .keyboard(keyCode: 36)
        // Measured on a real RC003 (2026-08-22): the TV key's keyboard
        // interface actually emits keyCode 10 (ISO §) with flags 0x100.
        // 50 was the historical value from the initial release and never
        // matched the hardware, so the suppressor missed the real event.
        case .tv: return .keyboard(keyCode: 10)
        case .home: return .keyboard(keyCode: 115)
        case .right: return .keyboard(keyCode: 124)
        case .left: return .keyboard(keyCode: 123)
        case .down: return .keyboard(keyCode: 125)
        case .up: return .keyboard(keyCode: 126)
        case .menu: return .keyboard(keyCode: 110)
        case .power: return .keyboard(keyCode: 90)
        case .volumeUp: return .systemKey(type: Int32(NX_KEYTYPE_SOUND_UP))
        case .volumeDown: return .systemKey(type: Int32(NX_KEYTYPE_SOUND_DOWN))
        case .back: return nil
        case .playPause: return .systemKey(type: Int32(NX_KEYTYPE_PLAY))
        case .mute: return .systemKey(type: Int32(NX_KEYTYPE_MUTE))
        // Chromecast / Google TV 的专有键在专属 HID 报告中读取，
        // 系统侧不会产生需要抑制的默认全局快捷键，因此无需拦截原生事件。
        case .youtube, .netflix, .input, .star: return nil
        case .bookmark, .settings, .channelUp, .channelDown, .primeVideo, .googlePlay: return nil
        case .pageUp: return .keyboard(keyCode: 116)
        case .pageDown: return .keyboard(keyCode: 121)
        case .delete: return .keyboard(keyCode: 51)
        }
    }

    var nativeEvents: Set<RemoteNativeEvent> {
        guard let nativeEvent else { return [] }
        return self == .tv ? [nativeEvent, .keyboard(keyCode: 50)] : [nativeEvent]
    }
}

enum RemoteNativeEvent: Hashable {
    case keyboard(keyCode: UInt16)
    case systemKey(type: Int32)
}

enum RemoteEventEdge: Equatable {
    case down
    case up
}

