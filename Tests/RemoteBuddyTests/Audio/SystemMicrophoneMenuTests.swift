import AppKit
import CoreAudio
import Foundation
import Testing
@testable import RemoteBuddy

@Suite("System microphone menu")
@MainActor
struct SystemMicrophoneMenuTests {
    private final class DummyTarget: NSObject, NSMenuDelegate {
        @objc func selectMic(_ sender: NSMenuItem) {}
        @objc func selectVoiceMode(_ sender: NSMenuItem) {}
    }

    private let noteTitle = "Usually unchanged—select the mic in your voice tool\nChanges here affect all apps"

    @Test func setDefaultInputDeviceWritesMatchedDeviceIDToSystemObject() {
        let devices = [
            AudioDeviceInfo(id: 42, uid: "built-in-mic", name: "MacBook Pro Microphone"),
            AudioDeviceInfo(id: 77, uid: "buddy-mic", name: "Remote Buddy Mic"),
        ]
        var writes: [(AudioObjectID, AudioObjectPropertySelector, AudioObjectPropertyScope, AudioDeviceID)] = []
        let writer: CoreAudioDevicePropertyWriter.Writer = { objectID, address, _, _, size, pointer in
            guard size == UInt32(MemoryLayout<AudioDeviceID>.size) else { return OSStatus(-1) }
            let value = pointer.assumingMemoryBound(to: AudioDeviceID.self).pointee
            writes.append((objectID, address.pointee.mSelector, address.pointee.mScope, value))
            return noErr
        }

        let updated = CoreAudioDeviceCatalog.setDefaultInputDevice(
            uid: "buddy-mic",
            availableInputDevices: { devices },
            isSettable: { _, _ in true },
            writer: writer
        )
        #expect(updated)
        #expect(writes.count == 1)
        #expect(writes[0].0 == AudioObjectID(kAudioObjectSystemObject))
        #expect(writes[0].1 == kAudioHardwarePropertyDefaultInputDevice)
        #expect(writes[0].2 == kAudioObjectPropertyScopeGlobal)
        #expect(writes[0].3 == 77)
    }

    @Test func setDefaultInputDeviceRejectsInvalidUnpluggedOrUnwritableTargets() {
        let devices = [
            AudioDeviceInfo(id: AudioDeviceID(kAudioObjectUnknown), uid: "unknown-id", name: "Broken"),
            AudioDeviceInfo(id: AudioDeviceID(kAudioObjectSystemObject), uid: "system-id", name: "System"),
            AudioDeviceInfo(id: 42, uid: "built-in-mic", name: "MacBook Pro Microphone"),
        ]
        var writeCount = 0
        let countingWriter: CoreAudioDevicePropertyWriter.Writer = { _, _, _, _, _, _ in
            writeCount += 1
            return noErr
        }

        #expect(!CoreAudioDeviceCatalog.setDefaultInputDevice(
            uid: "", availableInputDevices: { devices }, isSettable: { _, _ in true }, writer: countingWriter))
        #expect(!CoreAudioDeviceCatalog.setDefaultInputDevice(
            uid: "missing-uid", availableInputDevices: { devices }, isSettable: { _, _ in true }, writer: countingWriter))
        #expect(!CoreAudioDeviceCatalog.setDefaultInputDevice(
            uid: "unknown-id", availableInputDevices: { devices }, isSettable: { _, _ in true }, writer: countingWriter))
        #expect(!CoreAudioDeviceCatalog.setDefaultInputDevice(
            uid: "system-id", availableInputDevices: { devices }, isSettable: { _, _ in true }, writer: countingWriter))
        #expect(!CoreAudioDeviceCatalog.setDefaultInputDevice(
            uid: "built-in-mic", availableInputDevices: { devices }, isSettable: { _, _ in false }, writer: countingWriter))
        #expect(writeCount == 0)

        #expect(!CoreAudioDeviceCatalog.setDefaultInputDevice(
            uid: "built-in-mic",
            availableInputDevices: { devices },
            isSettable: { _, _ in true },
            writer: { _, _, _, _, _, _ in kAudioHardwareIllegalOperationError }
        ))
    }

    @Test func menuBuilderRendersDisabledEmptyItemWhenNoInputsExist() throws {
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "Stale", action: nil, keyEquivalent: ""))

        SystemMicrophoneMenuBuilder.populate(
            menu,
            devices: [],
            defaultInputUID: nil,
            noteTitle: noteTitle,
            emptyTitle: "No Microphones Available",
            target: DummyTarget(),
            action: #selector(DummyTarget.selectMic(_:))
        )

        #expect(menu.items.count == 3)
        #expect(menu.items[0].title == noteTitle)
        #expect(!menu.items[0].isEnabled)
        #expect(menu.items[0].action == nil)
        #expect(menu.items[0].attributedTitle == nil)
        #expect(menu.items[0].view != nil)
        #expect(menu.items[1].isSeparatorItem)
        #expect(menu.items[2].title == "No Microphones Available")
        #expect(!menu.items[2].isEnabled)
    }

    @Test func menuBuilderNoteItemUsesCrispNonInteractiveCustomView() throws {
        let menu = NSMenu()
        SystemMicrophoneMenuBuilder.populate(
            menu,
            devices: [],
            defaultInputUID: nil,
            noteTitle: noteTitle,
            emptyTitle: "No Microphones Available",
            target: DummyTarget(),
            action: #selector(DummyTarget.selectMic(_:))
        )

        let noteItem = try #require(menu.items.first)
        #expect(noteItem.title == noteTitle)
        #expect(!noteItem.isEnabled)
        #expect(noteItem.action == nil)
        #expect(noteItem.attributedTitle == nil)

        let noteView = try #require(noteItem.view)
        #expect(noteView.frame.width > 0)
        #expect(noteView.frame.height > 0)

        let label = try #require(noteView.subviews.compactMap { $0 as? NSTextField }.first)
        #expect(label.stringValue == noteTitle)
        #expect(label.textColor == .labelColor)
        #expect(!label.isEditable)
        #expect(!label.isSelectable)
    }

    @Test func menuBuilderPopulatesDevicesMarksDefaultAndReplacesOnRefresh() {
        let menu = NSMenu()
        let target = DummyTarget()
        let devices = [
            AudioDeviceInfo(id: 10, uid: "mic-1", name: "MacBook Pro Microphone"),
            AudioDeviceInfo(id: 20, uid: "mic-2", name: "Remote Buddy Mic"),
        ]

        SystemMicrophoneMenuBuilder.populate(
            menu,
            devices: devices,
            defaultInputUID: "mic-2",
            noteTitle: noteTitle,
            emptyTitle: "No Microphones Available",
            target: target,
            action: #selector(DummyTarget.selectMic(_:))
        )

        #expect(menu.items.count == 4)
        #expect(!menu.items[0].isEnabled)
        #expect(menu.items[0].action == nil)
        #expect(menu.items[1].isSeparatorItem)
        let deviceItems = Array(menu.items.dropFirst(2))
        #expect(deviceItems.map(\.title) == ["MacBook Pro Microphone", "Remote Buddy Mic"])
        #expect(deviceItems.map { $0.representedObject as? String } == ["mic-1", "mic-2"])
        #expect(deviceItems.map(\.state) == [.off, .on])
        #expect(deviceItems.allSatisfy { $0.target === target && $0.action == #selector(DummyTarget.selectMic(_:)) })

        SystemMicrophoneMenuBuilder.populate(
            menu,
            devices: [devices[0]],
            defaultInputUID: "mic-1",
            noteTitle: noteTitle,
            emptyTitle: "No Microphones Available",
            target: target,
            action: #selector(DummyTarget.selectMic(_:))
        )

        #expect(menu.items.count == 3)
        #expect(!menu.items[0].isEnabled)
        #expect(menu.items[1].isSeparatorItem)
        let refreshedItems = Array(menu.items.dropFirst(2))
        #expect(refreshedItems.map(\.title) == ["MacBook Pro Microphone"])
        #expect(refreshedItems.map(\.state) == [.on])
    }

    @Test func statusMenuPlacesVoiceInputModeAboveSystemMicrophone() throws {
        let defaults = EphemeralUserDefaults()
        let localization = LocalizationStore(settings: AppSettings(defaults: defaults))
        localization.select(.english)

        let target = DummyTarget()
        let built = RemoteBuddyAppDelegate.buildStatusMenu(
            connectionItem: NSMenuItem(title: "Status", action: nil, keyEquivalent: ""),
            localization: localization,
            target: target,
            delegate: target,
            canRestoreClipboard: false,
            supportItem: NSMenuItem(title: "Help & Support", action: nil, keyEquivalent: ""),
            versionItem: NSMenuItem(title: "Version 1.0", action: nil, keyEquivalent: "")
        )

        #expect(built.menu.delegate === target)
        #expect(built.voiceInputModeSubmenu.delegate === target)
        #expect(built.systemMicrophoneSubmenu.delegate === target)
        let titles = built.menu.items.map(\.title)
        #expect(!titles.contains(localization.text("menu.check_for_updates")))
        let reconnectIndex = try #require(titles.firstIndex(of: localization.text("connection.action.reconnect")))
        #expect(built.menu.items[reconnectIndex + 1].title == localization.text("menu.reset_voice_state"))
        let settingsIndex = try #require(titles.firstIndex(of: localization.text("menu.open_settings")))
        let voiceModeIndex = settingsIndex + 1
        let microphoneIndex = settingsIndex + 2
        #expect(built.menu.items.indices.contains(voiceModeIndex))
        #expect(built.menu.items.indices.contains(microphoneIndex))
        let voiceModeItem = built.menu.items[voiceModeIndex]
        #expect(voiceModeItem.title == localization.text("menu.voice_input_mode"))
        #expect(voiceModeItem.submenu === built.voiceInputModeSubmenu)
        let microphoneItem = built.menu.items[microphoneIndex]
        #expect(microphoneItem.title == localization.text("menu.system_microphone"))
        #expect(microphoneItem.submenu === built.systemMicrophoneSubmenu)
        let aboutIndex = try #require(titles.firstIndex(of: localization.text("menu.about")))
        let aboutItem = built.menu.items[aboutIndex]
        #expect(aboutItem.target === target)
        #expect(aboutItem.action == #selector(RemoteBuddyAppDelegate.showAboutFromStatusItem))
    }

    @Test func voiceInputModeMenuBuilderPopulatesEmptyAndMultipleModes() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let localization = LocalizationStore(settings: settings)
        localization.select(.simplifiedChinese)
        let target = DummyTarget()
        let menu = NSMenu()

        VoiceInputModeMenuBuilder.populate(
            menu,
            modes: VoiceInputModes(),
            localization: localization,
            isEnabled: true,
            target: target,
            action: #selector(DummyTarget.selectVoiceMode(_:))
        )
        #expect(menu.items.count == 1)
        #expect(menu.items[0].title == localization.text("menu.voice_input_mode.none"))
        #expect(!menu.items[0].isEnabled)

        var modes = VoiceInputModes()
        let weixinPlan = try #require(OnboardingVoicePairingPlan.resolve(
            tool: .weixin, controlSource: .chromecastRemote
        ))
        let doubaoPlan = try #require(OnboardingVoicePairingPlan.resolve(
            tool: .doubao, controlSource: .chromecastRemote, selectedShortcut: .rightOption
        ))
        modes.save(VoiceInputMode(
            binding: weixinPlan.binding.verified(at: Date()),
            bypassInputSourceSwitching: false,
            name: "微信语音"
        ), at: 0)
        modes.save(VoiceInputMode(
            binding: doubaoPlan.binding.verified(at: Date()),
            bypassInputSourceSwitching: true,
            name: "豆包翻译"
        ), at: 1)
        modes.select(1)

        VoiceInputModeMenuBuilder.populate(
            menu,
            modes: modes,
            localization: localization,
            isEnabled: true,
            target: target,
            action: #selector(DummyTarget.selectVoiceMode(_:))
        )
        #expect(menu.items.count == 2)
        #expect(menu.items.map(\.title) == ["微信语音", "豆包翻译"])
        #expect(menu.items.map(\.state) == [.off, .on])
        #expect(menu.items.compactMap { $0.representedObject as? Int } == [0, 1])
        #expect(menu.items.allSatisfy { $0.target === target && $0.action == #selector(DummyTarget.selectVoiceMode(_:)) })
        #expect(menu.items.allSatisfy { $0.isEnabled })

        VoiceInputModeMenuBuilder.populate(
            menu,
            modes: modes,
            localization: localization,
            isEnabled: false,
            target: target,
            action: #selector(DummyTarget.selectVoiceMode(_:))
        )
        #expect(menu.items.allSatisfy { !$0.isEnabled })
    }

    @Test func systemMicrophoneStringsResolveInBothLanguages() throws {
        let defaults = EphemeralUserDefaults()
        let localization = LocalizationStore(settings: AppSettings(defaults: defaults))

        for key in [
            "menu.reset_voice_state",
            "menu.voice_input_mode",
            "menu.voice_input_mode.none",
            "menu.system_microphone",
            "menu.system_microphone.note",
            "menu.system_microphone.none",
            "voice_mode.shortcuts",
            "voice_mode.shortcuts.open",
            "voice_mode.shortcuts.cycle",
            "voice_mode.shortcuts.apps",
        ] {
            localization.select(.english)
            #expect(localization.text(key) != key)
            localization.select(.simplifiedChinese)
            #expect(localization.text(key) != key)
        }
    }

    @Test func defaultInputFilterExcludesNonDefaultableHiddenDeadAndAggregateDevices() {
        let builtIn = AudioDeviceInfo(id: 93, uid: "BuiltInMicrophoneDevice", name: "MacBook Pro Microphone")
        let buddy = AudioDeviceInfo(id: 98, uid: "BuddyMic2ch_UID", name: "Remote Buddy Mic")
        let teams = AudioDeviceInfo(id: 53, uid: "MSLoopbackDriverDevice_UID", name: "Microsoft Teams Audio")
        let aggregate = AudioDeviceInfo(id: 120, uid: "CADefaultDeviceAggregate-123", name: "Aggregate")

        #expect(CoreAudioDeviceCatalog.shouldPresentAsDefaultInputDevice(
            builtIn, isAlive: true, isHidden: false, canBeDefaultInput: true))
        #expect(CoreAudioDeviceCatalog.shouldPresentAsDefaultInputDevice(
            buddy, isAlive: nil, isHidden: nil, canBeDefaultInput: nil))
        #expect(!CoreAudioDeviceCatalog.shouldPresentAsDefaultInputDevice(
            teams, isAlive: true, isHidden: false, canBeDefaultInput: false))
        #expect(!CoreAudioDeviceCatalog.shouldPresentAsDefaultInputDevice(
            builtIn, isAlive: true, isHidden: true, canBeDefaultInput: true))
        #expect(!CoreAudioDeviceCatalog.shouldPresentAsDefaultInputDevice(
            builtIn, isAlive: false, isHidden: false, canBeDefaultInput: true))
        #expect(!CoreAudioDeviceCatalog.shouldPresentAsDefaultInputDevice(
            aggregate, isAlive: true, isHidden: false, canBeDefaultInput: true))
    }
}
