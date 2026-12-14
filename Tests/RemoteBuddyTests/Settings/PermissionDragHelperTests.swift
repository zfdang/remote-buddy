import CoreGraphics
import Foundation
import Testing
@testable import RemoteBuddy

@Suite("Permission drag helper")
struct PermissionDragHelperTests {
    @Test func paneParsesPrivacyPaneIdentifier() {
        #expect(PermissionDragHelperPane(privacyPane: "Privacy_ListenEvent") == .inputMonitoring)
        #expect(PermissionDragHelperPane(privacyPane: "Privacy_Accessibility") == .accessibility)
        #expect(PermissionDragHelperPane(privacyPane: "Privacy_Bluetooth") == nil)
        #expect(PermissionDragHelperPane(privacyPane: "Privacy") == nil)
        #expect(PermissionDragHelperPane(privacyPane: "") == nil)
    }

    @Test func paneParsesSystemSettingsURLString() {
        #expect(
            PermissionDragHelperPane(
                settingsURLString: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"
            ) == .inputMonitoring
        )
        #expect(
            PermissionDragHelperPane(
                settingsURLString: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
            ) == .accessibility
        )
        #expect(
            PermissionDragHelperPane(
                settingsURLString: "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth"
            ) == nil
        )
        #expect(
            PermissionDragHelperPane(
                settingsURLString: "custom-scheme:com.apple.preference.security?Privacy_ListenEvent"
            ) == nil
        )
    }

    @Test func inputMonitoringPrefersBelowListWhenItFits() {
        let visibleFrame = CGRect(x: 0, y: 0, width: 1728, height: 1080)
        let windowFrame = CGRect(x: 400, y: 200, width: 715, height: 700)

        let result = PermissionDragHelperPlacementCalculator.place(
            windowFrame: windowFrame,
            visibleFrame: visibleFrame,
            pane: .inputMonitoring
        )

        #expect(result.placement == .belowList)
        #expect(result.cardOrigin.x == windowFrame.minX + PermissionDragHelperGeometry.listLeftOffset)
        #expect(
            result.cardOrigin.y == windowFrame.maxY
                - PermissionDragHelperGeometry.cardTopOffset
                - PermissionDragHelperGeometry.cardSize.height
        )
    }

    @Test func accessibilitySkipsBelowListAndPrefersSidecarRight() {
        let visibleFrame = CGRect(x: 0, y: 0, width: 1728, height: 1080)
        let windowFrame = CGRect(x: 400, y: 200, width: 715, height: 700)

        let result = PermissionDragHelperPlacementCalculator.place(
            windowFrame: windowFrame,
            visibleFrame: visibleFrame,
            pane: .accessibility
        )

        #expect(result.placement == .sidecarRight)
        #expect(result.cardOrigin.x == windowFrame.maxX + PermissionDragHelperGeometry.sidecarGap)
    }

    @Test func placementFallsBackToSidecarLeftWhenRightEdgeIsTight() {
        let visibleFrame = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let windowFrame = CGRect(x: 700, y: 120, width: 715, height: 700)

        let result = PermissionDragHelperPlacementCalculator.place(
            windowFrame: windowFrame,
            visibleFrame: visibleFrame,
            pane: .accessibility
        )

        #expect(result.placement == .sidecarLeft)
        #expect(
            result.cardOrigin.x == windowFrame.minX
                - PermissionDragHelperGeometry.sidecarGap
                - PermissionDragHelperGeometry.cardSize.width
        )
    }

    @Test func placementFallsBackToSafeAreaWhenBothSidesAreTight() {
        let visibleFrame = CGRect(x: 0, y: 0, width: 1000, height: 760)
        let windowFrame = CGRect(x: 150, y: 30, width: 715, height: 700)

        let result = PermissionDragHelperPlacementCalculator.place(
            windowFrame: windowFrame,
            visibleFrame: visibleFrame,
            pane: .accessibility
        )

        #expect(result.placement == .safeArea)
        #expect(
            result.cardOrigin.x == visibleFrame.maxX
                - PermissionDragHelperGeometry.safeAreaMargin
                - PermissionDragHelperGeometry.cardSize.width
        )
        #expect(
            result.cardOrigin.y == visibleFrame.minY
                + PermissionDragHelperGeometry.safeAreaMargin
        )
    }

    @Test func panelOriginAppliesSymmetricInset() {
        let cardOrigin = CGPoint(x: 500, y: 300)
        let panelOrigin = PermissionDragHelperPlacementCalculator.panelOrigin(for: cardOrigin)
        #expect(panelOrigin.x == cardOrigin.x - PermissionDragHelperGeometry.panelInset)
        #expect(panelOrigin.y == cardOrigin.y - PermissionDragHelperGeometry.panelInset)
    }

    @Test @MainActor func localizedCopyIsPopulatedForEnglishAndSimplifiedChinese() {
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let localization = LocalizationStore(settings: settings)

        for language in [AppLanguage.english, .simplifiedChinese] {
            localization.select(language)
            let copy = PermissionDragHelperCopy(localization: localization)
            #expect(!copy.product.isEmpty)
            #expect(copy.drag != "permission.drag_helper.drag")
            #expect(copy.hint != "permission.drag_helper.hint")
            #expect(copy.idle != "permission.drag_helper.idle")
            #expect(copy.checking != "permission.drag_helper.checking")
            #expect(copy.waiting != "permission.drag_helper.waiting")
            #expect(copy.added != "permission.drag_helper.added")
            #expect(copy.dragFailed != "permission.drag_helper.drag_failed")
            #expect(copy.reopen != "permission.drag_helper.reopen")
            #expect(copy.close != "common.action.close")
            #expect(copy.accessibilityLabel != "permission.drag_helper.accessibility_label")
        }
    }
}
