import Foundation
import Testing
@testable import RemoteBuddy

@Suite("General app tips")
struct GeneralAppTipsTests {
    @Test @MainActor func tipsCatalogHasUniqueIDsAndNonEmptyLocalization() {
        let tips = GeneralAppTip.all
        #expect(tips.count == 19)
        #expect(Set(tips.map(\.id)).count == tips.count)
        #expect(tips.allSatisfy { !$0.systemImage.isEmpty })

        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let localization = LocalizationStore(settings: settings)
        let commonKeys = [
            "settings.general.tips.title",
            "settings.general.tips.previous",
            "settings.general.tips.next",
            "settings.general.tips.learn_more",
        ]

        for language in [AppLanguage.simplifiedChinese, .english] {
            localization.select(language)
            for key in commonKeys {
                let localized = localization.text(key)
                #expect(!localized.isEmpty && localized != key)
            }
            for tip in tips {
                let title = localization.text(tip.titleKey)
                let summary = localization.text(tip.summaryKey)
                #expect(!title.isEmpty && title != tip.titleKey)
                #expect(!summary.isEmpty && summary != tip.summaryKey)
            }
        }
    }

    @Test func visitRotationAdvancesAndWrapsAndScreenshotHarnessStaysDeterministic() {
        let count = GeneralAppTip.all.count
        let defaults = EphemeralUserDefaults()

        var observed: [Int] = []
        for _ in 0..<(count + 2) {
            observed.append(
                GeneralAppTipRotation.selectTipIndexForVisit(
                    defaults: defaults,
                    count: count,
                    isScreenshotHarness: false
                )
            )
        }
        let expected = Array(0..<count) + [0, 1]
        #expect(observed == expected)

        let storedBeforeHarness = defaults.integer(forKey: AppSettings.Keys.nextGeneralTipIndex)
        for _ in 0..<3 {
            #expect(
                GeneralAppTipRotation.selectTipIndexForVisit(
                    defaults: defaults,
                    count: count,
                    isScreenshotHarness: true
                ) == 0
            )
        }
        #expect(defaults.integer(forKey: AppSettings.Keys.nextGeneralTipIndex) == storedBeforeHarness)
    }

    @Test func manualSteppingWrapsAroundAndUpdatesNextVisitIndex() {
        let count = GeneralAppTip.all.count
        let defaults = EphemeralUserDefaults()

        let wrappedBackward = GeneralAppTipRotation.step(
            from: 0,
            delta: -1,
            count: count,
            defaults: defaults,
            isScreenshotHarness: false
        )
        #expect(wrappedBackward == count - 1)

        let wrappedForward = GeneralAppTipRotation.step(
            from: count - 1,
            delta: 1,
            count: count,
            defaults: defaults,
            isScreenshotHarness: false
        )
        #expect(wrappedForward == 0)

        let stepped = GeneralAppTipRotation.step(
            from: 0,
            delta: 2,
            count: count,
            defaults: defaults,
            isScreenshotHarness: false
        )
        #expect(stepped == 2)
        #expect(
            GeneralAppTipRotation.selectTipIndexForVisit(
                defaults: defaults,
                count: count,
                isScreenshotHarness: false
            ) == 3 % count
        )
    }

    @Test func faqLinksPointToExistingAnchorsInBothFAQPages() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let zhFAQURL = repoRoot.appendingPathComponent("pages/faq.html")
        let enFAQURL = repoRoot.appendingPathComponent("pages/faq_en.html")

        let zhHTML = try String(contentsOf: zhFAQURL, encoding: .utf8)
        let enHTML = try String(contentsOf: enFAQURL, encoding: .utf8)

        let cardPattern = try NSRegularExpression(pattern: #"<details class="troubleshooting-card"(?:\s+id="([^"]+)")?"#)
        func extractCardIDs(from html: String) -> (total: Int, ids: [String]) {
            let nsHTML = html as NSString
            let matches = cardPattern.matches(in: html, range: NSRange(location: 0, length: nsHTML.length))
            let ids = matches.compactMap { match -> String? in
                let range = match.range(at: 1)
                guard range.location != NSNotFound else { return nil }
                return nsHTML.substring(with: range)
            }
            return (matches.count, ids)
        }

        let zhCards = extractCardIDs(from: zhHTML)
        let enCards = extractCardIDs(from: enHTML)

        #expect(zhCards.total > 0)
        #expect(zhCards.ids.count == zhCards.total)
        #expect(enCards.ids.count == enCards.total)
        #expect(Set(zhCards.ids).count == zhCards.ids.count)
        #expect(Set(enCards.ids).count == enCards.ids.count)
        #expect(zhCards.ids == enCards.ids)

        let validIDs = Set(zhCards.ids)
        for tip in GeneralAppTip.all {
            let anchor = tip.faqItem.rawValue
            #expect(validIDs.contains(anchor), "Missing FAQ anchor \(anchor)")
            #expect(
                tip.faqURL(for: Locale(identifier: "zh_CN")).absoluteString
                    == "https://remote.zfdang.com/faq.html#\(anchor)"
            )
            #expect(
                tip.faqURL(for: Locale(identifier: "en_US")).absoluteString
                    == "https://remote.zfdang.com/faq_en.html#\(anchor)"
            )
        }
    }
}
