/// Product scope, separate from the catalog admitting validated hardware connections.
/// Adapter readiness is separate from allowing a device to be selected for setup.
enum RemoteSetupDevice: String, CaseIterable, Identifiable {
    case chromecastG9N9N
    case onnVoiceRemote
    case g10sProBT
    case xiaomi
    case t1Remote
    case googleStreamerGY3LE
    case siriRemote

    var id: String { rawValue }
    var titleKey: String { "remote.catalog.\(rawValue).title" }

    /// Only devices with an available adapter can enter connection setup.
    var onboardingSource: OnboardingControlSource? {
        guard let descriptor = RemoteCatalog.descriptor(for: self) else { return nil }
        return descriptor.canStartSetup ? descriptor.controlSource : nil
    }

    var canStartSetup: Bool { onboardingSource != nil }

    static func device(for source: OnboardingControlSource) -> Self? {
        allCases.first { $0.onboardingSource == source }
    }

    /// Bundled device artwork: G9N9N uses the supplied real photograph.
    var illustrationResource: String {
        if self == .siriRemote { return "SiriRemoteA2854Illustration" }
        return RemoteCatalog.descriptor(for: self)?.setupIllustrationResource ?? ""
    }

    var icon: String {
        if self == .siriRemote { return "appletvremote.gen4.fill" }
        return RemoteCatalog.descriptor(for: self)?.setupIconSystemName ?? "antenna.radiowaves.left.and.right"
    }

    /// Google manufacturer model numbers, not player models or seller compatibility labels.
    var googleHardwareModelNumber: String? {
        RemoteCatalog.descriptor(for: self)?.googleHardwareModelNumber
    }
}
