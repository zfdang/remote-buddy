import ApplicationServices
import Testing
@testable import RemoteBuddy

@Suite("Manual accessibility fallback policy")
struct ManualAccessibilityFallbackTests {
    @Test(arguments: [AXError.notImplemented, .attributeUnsupported])
    func marksUnsupportedElectronFallbacks(error: AXError) {
        #expect(KeyboardInjector.manualAccessibilityFallbackIsUnsupported(error))
    }

    @Test(arguments: [AXError.success, .apiDisabled, .cannotComplete, .invalidUIElement])
    func keepsOtherFallbackErrorsEligibleForRetry(error: AXError) {
        #expect(!KeyboardInjector.manualAccessibilityFallbackIsUnsupported(error))
    }

    @Test func logsFirstFailureAndSuppressesRepeatedUnsupportedFallback() {
        #expect(KeyboardInjector.shouldLogManualAccessibility(
            result: .notImplemented, attempt: 0, alreadyLoggedSuccess: false,
            fallbackPreviouslyUnsupported: false
        ))
        #expect(!KeyboardInjector.shouldLogManualAccessibility(
            result: .attributeUnsupported, attempt: 0, alreadyLoggedSuccess: false,
            fallbackPreviouslyUnsupported: true
        ))
        #expect(KeyboardInjector.shouldLogManualAccessibility(
            result: .apiDisabled, attempt: 0, alreadyLoggedSuccess: false,
            fallbackPreviouslyUnsupported: true
        ))
        #expect(KeyboardInjector.shouldLogManualAccessibility(
            result: .cannotComplete, attempt: 0, alreadyLoggedSuccess: false,
            fallbackPreviouslyUnsupported: true
        ))
        #expect(KeyboardInjector.shouldLogManualAccessibility(
            result: .success, attempt: 0, alreadyLoggedSuccess: false,
            fallbackPreviouslyUnsupported: true
        ))
        #expect(!KeyboardInjector.shouldLogManualAccessibility(
            result: .success, attempt: 1, alreadyLoggedSuccess: true,
            fallbackPreviouslyUnsupported: false
        ))
    }

    @Test func tokenStillNamesTheAttributeThatAnswered() {
        #expect(KeyboardInjector.manualAccessibilityResultToken(
            primary: .attributeUnsupported, fallback: .notImplemented
        ) == "fallback_enhanced_not_implemented")
        #expect(KeyboardInjector.manualAccessibilityEffectiveResult(
            primary: .attributeUnsupported, fallback: .notImplemented
        ) == .notImplemented)
    }
}
