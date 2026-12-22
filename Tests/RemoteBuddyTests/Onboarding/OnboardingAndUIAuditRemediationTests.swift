import Darwin
import Foundation
import Testing
@testable import RemoteBuddy

@Suite("Onboarding and UI audit remediation")
struct OnboardingAndUIAuditRemediationTests {
    @Test @MainActor func skipOnboardingAtomicallyRestoresPreviouslyVerifiedVoiceToolBinding() {
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let verified = VoiceToolUserBinding(
            tool: .macosDictation,
            shortcut: .function,
            gestureMode: .toggle,
            source: .documentedDefault,
            validationState: .verified,
            verifiedToolVersion: nil,
            verifiedAt: Date()
        )
        settings.verifiedVoiceToolBinding = verified
        settings.onboardingVoiceTool = .macosDictation
        settings.voiceKeyMode = .function
        settings.voiceTapModeEnabled = true

        // User switches to another tool during onboarding without completing verification, then skips.
        settings.setOnboardingVoiceTool(.doubao)
        settings.skipOnboarding()

        #expect(settings.onboardingVoiceTool == .macosDictation)
        #expect(settings.onboardingPreferredGesture == .toggle)
        #expect(settings.voiceKeyMode == .function)
        #expect(settings.voiceTapModeEnabled == true)
    }

    @Test func commonPhraseFileReaderRejectsFIFOAndDirectoryWithoutBlocking() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("common-phrase-reader-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        #expect(throws: CommonPhraseFileReader.ReadError.unsupportedFileType) {
            _ = try CommonPhraseFileReader.read(from: tempDir)
        }

        let fifoURL = tempDir.appendingPathComponent("pipe.fifo")
        #expect(mkfifo(fifoURL.path, 0o600) == 0)
        #expect(throws: CommonPhraseFileReader.ReadError.unsupportedFileType) {
            _ = try CommonPhraseFileReader.read(from: fifoURL)
        }

        let regularURL = tempDir.appendingPathComponent("phrases.txt")
        try Data("hello".utf8).write(to: regularURL)
        let data = try CommonPhraseFileReader.read(from: regularURL)
        #expect(String(data: data, encoding: .utf8) == "hello")
    }

    @Test @MainActor func updateCustomApplicationIntegrationSharesValidationWithAdd() {
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let first = CustomApplicationIntegration(
            displayName: "App One",
            bundleIdentifier: "com.example.one",
            applicationPath: "/Applications/One.app"
        )
        let second = CustomApplicationIntegration(
            displayName: "App Two",
            bundleIdentifier: "com.example.two",
            applicationPath: "/Applications/Two.app"
        )
        #expect(settings.addCustomApplicationIntegration(first) == first.id)
        #expect(settings.addCustomApplicationIntegration(second) == second.id)

        // Updating self with same bundle ID succeeds.
        var renamedFirst = first
        renamedFirst.displayName = "App One Renamed"
        #expect(settings.updateCustomApplicationIntegration(renamedFirst) == true)
        #expect(settings.customApplicationIntegration(id: first.id)?.displayName == "App One Renamed")

        // Updating to empty bundle ID is rejected.
        var emptyBundle = first
        emptyBundle.bundleIdentifier = "   "
        #expect(settings.updateCustomApplicationIntegration(emptyBundle) == false)

        // Updating to duplicate bundle ID of another integration is rejected.
        var duplicateBundle = first
        duplicateBundle.bundleIdentifier = "com.example.two"
        #expect(settings.updateCustomApplicationIntegration(duplicateBundle) == false)

        // Updating to a catalog app bundle ID is rejected because catalog apps already have a unified entry.
        var catalogBundle = first
        catalogBundle.bundleIdentifier = ApplicationIntegration.weChat.bundleIdentifier
        #expect(settings.updateCustomApplicationIntegration(catalogBundle) == false)
    }

    @Test @MainActor func noticeBubbleUsesAppLanguageLocalizationForAccessibilityLabels() {
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let localization = LocalizationStore(settings: settings)

        localization.select(.english)
        let enPrefix = NoticeTier.error.accessibilityPrefixKey.map { localization.text($0) }
        let enDismiss = localization.text("notice.accessibility.dismiss")

        localization.select(.simplifiedChinese)
        let zhPrefix = NoticeTier.error.accessibilityPrefixKey.map { localization.text($0) }
        let zhDismiss = localization.text("notice.accessibility.dismiss")

        #expect(enPrefix != nil && zhPrefix != nil && enPrefix != zhPrefix)
        #expect(!enDismiss.isEmpty && !zhDismiss.isEmpty && enDismiss != zhDismiss)
    }
}
