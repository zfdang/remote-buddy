import SwiftUI

struct GeneralAppTip: Identifiable, Equatable {
    let id: String
    let systemImage: String
    let titleKey: String
    let summaryKey: String
    let faqItem: AppLinks.FAQItem

    func faqURL(for locale: Locale) -> URL {
        AppLinks.faq(faqItem, for: locale)
    }

    static let all: [GeneralAppTip] = [
        GeneralAppTip(
            id: "app_integrations",
            systemImage: "scope",
            titleKey: "settings.general.tips.app_integrations.title",
            summaryKey: "settings.general.tips.app_integrations.summary",
            faqItem: .appIntegrationsOverview
        ),
        GeneralAppTip(
            id: "per_app_mapping",
            systemImage: "square.grid.2x2",
            titleKey: "settings.general.tips.per_app_mapping.title",
            summaryKey: "settings.general.tips.per_app_mapping.summary",
            faqItem: .perAppMapping
        ),
        GeneralAppTip(
            id: "common_phrases",
            systemImage: "text.quote",
            titleKey: "settings.general.tips.common_phrases.title",
            summaryKey: "settings.general.tips.common_phrases.summary",
            faqItem: .commonPhrases
        ),
        GeneralAppTip(
            id: "multi_gesture",
            systemImage: "hand.tap",
            titleKey: "settings.general.tips.multi_gesture.title",
            summaryKey: "settings.general.tips.multi_gesture.summary",
            faqItem: .buttonMappingActions
        ),
        GeneralAppTip(
            id: "hold_tap_translation",
            systemImage: "waveform",
            titleKey: "settings.general.tips.hold_tap_translation.title",
            summaryKey: "settings.general.tips.hold_tap_translation.summary",
            faqItem: .inputToolHoldVsTap
        ),
        GeneralAppTip(
            id: "auto_mic_switching",
            systemImage: "mic.circle",
            titleKey: "settings.general.tips.auto_mic_switching.title",
            summaryKey: "settings.general.tips.auto_mic_switching.summary",
            faqItem: .microphoneSelectionComparison
        ),
        GeneralAppTip(
            id: "bluetooth_headphones_with_remote",
            systemImage: "headphones",
            titleKey: "settings.general.tips.bluetooth_headphones_with_remote.title",
            summaryKey: "settings.general.tips.bluetooth_headphones_with_remote.summary",
            faqItem: .microphoneSelectionComparison
        ),
        GeneralAppTip(
            id: "global_voice_shortcut",
            systemImage: "globe",
            titleKey: "settings.general.tips.global_voice_shortcut.title",
            summaryKey: "settings.general.tips.global_voice_shortcut.summary",
            faqItem: .globalVoiceShortcut
        ),
        GeneralAppTip(
            id: "avoid_fn_shortcut",
            systemImage: "command",
            titleKey: "settings.general.tips.avoid_fn_shortcut.title",
            summaryKey: "settings.general.tips.avoid_fn_shortcut.summary",
            faqItem: .chooseVoiceShortcut
        ),
        GeneralAppTip(
            id: "switch_wetype_doubao",
            systemImage: "arrow.left.arrow.right",
            titleKey: "settings.general.tips.switch_wetype_doubao.title",
            summaryKey: "settings.general.tips.switch_wetype_doubao.summary",
            faqItem: .temporaryVoiceShortcut
        ),
        GeneralAppTip(
            id: "chatterfly_multi_mode",
            systemImage: "arrow.triangle.2.circlepath",
            titleKey: "settings.general.tips.chatterfly_multi_mode.title",
            summaryKey: "settings.general.tips.chatterfly_multi_mode.summary",
            faqItem: .chatterflyMultiMode
        ),
        GeneralAppTip(
            id: "other_voice_apps",
            systemImage: "waveform.circle",
            titleKey: "settings.general.tips.other_voice_apps.title",
            summaryKey: "settings.general.tips.other_voice_apps.summary",
            faqItem: .supportedInputMethods
        ),
        GeneralAppTip(
            id: "custom_override_builtin_integration",
            systemImage: "slider.horizontal.3",
            titleKey: "settings.general.tips.custom_override_builtin_integration.title",
            summaryKey: "settings.general.tips.custom_override_builtin_integration.summary",
            faqItem: .customIntegrations
        ),
        GeneralAppTip(
            id: "position_fallback_focus",
            systemImage: "viewfinder",
            titleKey: "settings.general.tips.position_fallback_focus.title",
            summaryKey: "settings.general.tips.position_fallback_focus.summary",
            faqItem: .customIntegrations
        ),
        GeneralAppTip(
            id: "hid_compatibility_mode",
            systemImage: "keyboard",
            titleKey: "settings.general.tips.hid_compatibility_mode.title",
            summaryKey: "settings.general.tips.hid_compatibility_mode.summary",
            faqItem: .shortcutHIDMode
        ),
        GeneralAppTip(
            id: "g9n9n_browser_presets",
            systemImage: "safari",
            titleKey: "settings.general.tips.g9n9n_browser_presets.title",
            summaryKey: "settings.general.tips.g9n9n_browser_presets.summary",
            faqItem: .perAppMapping
        ),
        GeneralAppTip(
            id: "direct_passthrough",
            systemImage: "forward.fill",
            titleKey: "settings.general.tips.direct_passthrough.title",
            summaryKey: "settings.general.tips.direct_passthrough.summary",
            faqItem: .directPassthrough
        ),
        GeneralAppTip(
            id: "url_scheme_shortcuts",
            systemImage: "link",
            titleKey: "settings.general.tips.url_scheme_shortcuts.title",
            summaryKey: "settings.general.tips.url_scheme_shortcuts.summary",
            faqItem: .buttonMappingActions
        ),
        GeneralAppTip(
            id: "detect_new_remote",
            systemImage: "antenna.radiowaves.left.and.right",
            titleKey: "settings.general.tips.detect_new_remote.title",
            summaryKey: "settings.general.tips.detect_new_remote.summary",
            faqItem: .supportedRemotes
        ),
    ]
}

enum GeneralAppTipRotation {
    static func normalizedIndex(_ index: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return ((index % count) + count) % count
    }

    static func selectTipIndexForVisit(
        defaults: UserDefaults,
        count: Int,
        isScreenshotHarness: Bool = SettingsVisualRenderingPolicy.isScreenshotHarness
    ) -> Int {
        guard count > 0, !isScreenshotHarness else { return 0 }
        let stored = defaults.integer(forKey: AppSettings.Keys.nextGeneralTipIndex)
        let current = normalizedIndex(stored, count: count)
        defaults.set(normalizedIndex(current + 1, count: count), forKey: AppSettings.Keys.nextGeneralTipIndex)
        return current
    }

    static func step(
        from currentIndex: Int,
        delta: Int,
        count: Int,
        defaults: UserDefaults,
        isScreenshotHarness: Bool = SettingsVisualRenderingPolicy.isScreenshotHarness
    ) -> Int {
        let next = normalizedIndex(currentIndex + delta, count: count)
        if !isScreenshotHarness && count > 0 {
            defaults.set(normalizedIndex(next + 1, count: count), forKey: AppSettings.Keys.nextGeneralTipIndex)
        }
        return next
    }
}

struct GeneralAppTipsSection: View {
    let defaults: UserDefaults
    let tips: [GeneralAppTip] = GeneralAppTip.all

    @EnvironmentObject private var localization: LocalizationStore
    @State private var currentIndex: Int = 0
    @State private var hasLoadedForVisit = false

    private var currentTip: GeneralAppTip {
        tips[GeneralAppTipRotation.normalizedIndex(currentIndex, count: tips.count)]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                Text(localization.text("settings.general.tips.title"))
                    .font(AppTheme.sectionTitleFont)
                Spacer()
                Text("\(GeneralAppTipRotation.normalizedIndex(currentIndex, count: tips.count) + 1) / \(tips.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Button {
                    currentIndex = GeneralAppTipRotation.step(
                        from: currentIndex,
                        delta: -1,
                        count: tips.count,
                        defaults: defaults
                    )
                } label: {
                    Image(systemName: "chevron.left")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityLabel(localization.text("settings.general.tips.previous"))
                .help(localization.text("settings.general.tips.previous"))
                .accessibilityIdentifier("general-tips-previous-button")

                Button {
                    currentIndex = GeneralAppTipRotation.step(
                        from: currentIndex,
                        delta: 1,
                        count: tips.count,
                        defaults: defaults
                    )
                } label: {
                    Image(systemName: "chevron.right")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityLabel(localization.text("settings.general.tips.next"))
                .help(localization.text("settings.general.tips.next"))
                .accessibilityIdentifier("general-tips-next-button")
            }

            GlassPanel {
                HStack(spacing: 14) {
                    Image(systemName: currentTip.systemImage)
                        .font(.title2)
                        .foregroundStyle(Color.accentColor)
                        .frame(width: AppTheme.leadingIconWidth)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(localization.text(currentTip.titleKey))
                            .font(.headline)
                        Text(localization.text(currentTip.summaryKey))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 12)
                    Link(destination: currentTip.faqURL(for: localization.locale)) {
                        HStack(spacing: 3) {
                            Text(localization.text("settings.general.tips.learn_more"))
                            Image(systemName: "arrow.up.right")
                                .font(.caption2.weight(.semibold))
                        }
                        .font(.callout.weight(.medium))
                    }
                    .accessibilityIdentifier("general-tips-learn-more-link")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("general-tips-section")
        .onAppear {
            guard !hasLoadedForVisit else { return }
            hasLoadedForVisit = true
            currentIndex = GeneralAppTipRotation.selectTipIndexForVisit(
                defaults: defaults,
                count: tips.count
            )
        }
    }
}
