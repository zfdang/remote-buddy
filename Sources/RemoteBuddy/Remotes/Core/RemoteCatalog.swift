import Foundation

enum RemoteCatalog {
    static let allDescriptors: [RemoteDescriptor] = [
        XiaomiRemoteDescriptor.rc001,
        XiaomiRemoteDescriptor.rc003,
        ChromecastG9N9NDescriptor.descriptor,
        GoogleStreamerGY3LEDescriptor.descriptor,
        T1RemoteDescriptor.descriptor,
        G10SProBTDescriptor.descriptor,
        OnnVoiceRemoteDescriptor.descriptor,
        UnknownRemoteDescriptor.descriptor,
    ]

    private static let descriptorsByModel: [RemoteModel: RemoteDescriptor] = Dictionary(
        uniqueKeysWithValues: allDescriptors.map { ($0.model, $0) }
    )

    private static let descriptorsBySetupDevice: [RemoteSetupDevice: RemoteDescriptor] = [
        .chromecastG9N9N: ChromecastG9N9NDescriptor.descriptor,
        .t1Remote: T1RemoteDescriptor.descriptor,
        .g10sProBT: G10SProBTDescriptor.descriptor,
        .xiaomi: XiaomiRemoteDescriptor.rc003,
        .googleStreamerGY3LE: GoogleStreamerGY3LEDescriptor.descriptor,
        .onnVoiceRemote: OnnVoiceRemoteDescriptor.descriptor,
    ]

    private static let descriptorsByControlSource: [OnboardingControlSource: RemoteDescriptor] = [
        .xiaomiRemote: XiaomiRemoteDescriptor.rc003,
        .t1Remote: T1RemoteDescriptor.descriptor,
        .g10sProBT: G10SProBTDescriptor.descriptor,
        .chromecastRemote: ChromecastG9N9NDescriptor.descriptor,
        .googleStreamerRemote: GoogleStreamerGY3LEDescriptor.descriptor,
        .onnVoiceRemote: OnnVoiceRemoteDescriptor.descriptor,
    ]

    static func descriptor(for model: RemoteModel) -> RemoteDescriptor {
        descriptorsByModel[model] ?? UnknownRemoteDescriptor.descriptor
    }

    static func descriptor(for setupDevice: RemoteSetupDevice) -> RemoteDescriptor? {
        descriptorsBySetupDevice[setupDevice]
    }

    static func descriptor(for controlSource: OnboardingControlSource) -> RemoteDescriptor? {
        descriptorsByControlSource[controlSource]
    }

    /// 按 DIS 型号串识别型号。只有目录里登记了 `disModelNumbers` 的型号才会命中，
    /// 未登记的型号返回 nil，型号不猜。
    static func model(matchingDISModelNumber raw: String) -> RemoteModel? {
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !normalized.isEmpty else { return nil }
        return allDescriptors.first { descriptor in
            descriptor.disModelNumbers.contains { normalized.contains($0) }
        }?.model
    }

    /// 该型号应该用的真机图资源名；目录里没有这个型号（包括 `.unknown`）返回 nil，
    /// 调用方必须显示「未识别」占位，不允许套用任何真机图。
    static func photoResource(for model: RemoteModel) -> String? {
        descriptor(for: model).photoResource
    }

    static func mappingLayout(for model: RemoteModel) -> RemoteMappingLayoutSpec {
        descriptor(for: model).mappingLayout ?? XiaomiRemoteDescriptor.mappingLayout
    }

    @MainActor
    static func defaultMappings(for model: RemoteModel) -> RemoteDeviceMappings {
        let descriptor = descriptor(for: model)
        let buttons = descriptor.customizableButtons
        var bindings = Dictionary(uniqueKeysWithValues: buttons.map {
            ($0, AppSettings.defaultBindings[$0] ?? .disabled)
        })
        for (button, action) in descriptor.defaultButtonBindingOverrides {
            bindings[button] = action
        }
        var secondary = AppSettings.defaultSecondaryBindings.filter {
            buttons.contains($0.key) && !descriptor.singleClickOnlyButtons.contains($0.key)
        }
        for (button, triggers) in descriptor.defaultSecondaryBindingOverrides {
            secondary[button] = triggers
        }
        return RemoteDeviceMappings(
            buttonBindings: bindings,
            buttonShortcuts: [:],
            secondaryButtonBindings: secondary,
            applicationButtonProfiles: descriptor.defaultApplicationProfiles
        )
    }

    static let allCommonPhraseExtraButtons: [RemoteButton] = {
        var seen = Set<RemoteButton>()
        var result: [RemoteButton] = []
        for descriptor in allDescriptors {
            for row in descriptor.commonPhraseExtraRows {
                for case let button? in row where seen.insert(button).inserted {
                    result.append(button)
                }
            }
        }
        return result
    }()

    static func onboardingPhotoKind(
        source: OnboardingControlSource,
        selectedModel: RemoteModel?,
        selectedDevice: RemoteSetupDevice? = nil
    ) -> OnboardingRemotePhotoKind {
        switch source {
        case .unselected:
            return .placeholder
        case .xiaomiRemote:
            // Only a Xiaomi profile may refine the image. A previously selected
            // Apple/Chromecast profile must never replace the Xiaomi card artwork.
            if let selectedModel,
               descriptor(for: selectedModel).controlSource == .xiaomiRemote {
                guard let resource = photoResource(for: selectedModel) else {
                    return .placeholder
                }
                return .bundled(resourceName: resource)
            }
            return .bundled(
                resourceName: descriptor(for: .xiaomiRemote)?.setupIllustrationResource
                    ?? "BuddyRemoteIllustration"
            )
        default:
            if let selectedDevice,
               selectedDevice.onboardingSource == source,
               let resource = descriptor(for: selectedDevice)?.setupIllustrationResource {
                return .bundled(resourceName: resource)
            }
            if let resource = descriptor(for: source)?.setupIllustrationResource {
                return .bundled(resourceName: resource)
            }
            return .placeholder
        }
    }

    static let bluetoothAdmissionRules: [RemoteBluetoothAdmissionRule] = [
        RemoteBluetoothAdmissionRule(
            family: .googleATVV,
            defaultRecognizedName: "G9N9N",
            matchesCandidateName: { G9N9NProtocol.isCandidateName($0) }
        ),
        RemoteBluetoothAdmissionRule(
            family: .g10sProBT,
            defaultRecognizedName: "G10_REMOTE",
            matchesCandidateName: { G10SProBTProtocol.isCandidateName($0) }
        ),
        RemoteBluetoothAdmissionRule(
            family: .t1Remote,
            defaultRecognizedName: "T1-Remote",
            matchesCandidateName: { T1RemoteProtocol.isCandidateName($0) }
        ),
        RemoteBluetoothAdmissionRule(
            family: .onnVoiceRemote,
            defaultRecognizedName: "TV BLE Remote",
            matchesCandidateName: { OnnVoiceRemoteProtocol.isCandidateName($0) }
        ),
        RemoteBluetoothAdmissionRule(
            family: .xiaomi,
            defaultRecognizedName: "小米蓝牙语音遥控器",
            matchesCandidateName: { XiaomiVoiceRemoteNameMatcher.matches($0) }
        ),
    ]

    static func standardHIDIdentities(for families: Set<RemoteProtocolFamily>) -> [RemoteHIDIdentity] {
        var seen = Set<RemoteHIDIdentity>()
        var result: [RemoteHIDIdentity] = []
        for descriptor in allDescriptors {
            guard let family = descriptor.protocolFamily,
                  families.contains(family),
                  let identity = descriptor.standardHIDIdentity,
                  seen.insert(identity).inserted else {
                continue
            }
            result.append(identity)
        }
        return result
    }

    @MainActor
    static func makeHIDAdapters() -> [RemoteProtocolFamily: any RemoteHIDProtocolAdapter] {
        [
            .xiaomi: XiaomiHIDAdapter(),
            .googleATVV: GoogleATVVHIDAdapter(),
            .t1Remote: T1RemoteHIDAdapter(),
            .g10sProBT: G10SProBTHIDAdapter(),
            .onnVoiceRemote: OnnVoiceRemoteHIDAdapter(),
        ]
    }

    static func hidKeyMappingSpec(for family: RemoteHIDMappingFamily) -> RemoteHIDKeyMappingSpec {
        switch family {
        case .xiaomi:
            return XiaomiHIDAdapter.keyMappingSpec
        case .t1Remote:
            return T1RemoteHIDAdapter.keyMappingSpec
        }
    }

    // Match T1 identities before Xiaomi so T1-specific neutralization always wins if configured.
    static let allHIDKeyMappingSpecs: [RemoteHIDKeyMappingSpec] = [
        T1RemoteHIDAdapter.keyMappingSpec,
        XiaomiHIDAdapter.keyMappingSpec,
    ]

    static func allowsHIDSeizure(for family: RemoteProtocolFamily) -> Bool {
        let matching = allDescriptors.filter { $0.protocolFamily == family }
        assert(
            Set(matching.map(\.allowsHIDSeizure)).count <= 1,
            "Descriptors in protocol family \(family.rawValue) disagree on allowsHIDSeizure"
        )
        return matching.first?.allowsHIDSeizure ?? true
    }

    static func requiresPowerKeySuppressionForHIDMonitoring(for family: RemoteProtocolFamily) -> Bool {
        let matching = allDescriptors.filter { $0.protocolFamily == family }
        assert(
            Set(matching.map(\.requiresPowerKeySuppressionForHIDMonitoring)).count <= 1,
            "Descriptors in protocol family \(family.rawValue) disagree on requiresPowerKeySuppressionForHIDMonitoring"
        )
        return matching.first?.requiresPowerKeySuppressionForHIDMonitoring ?? true
    }
}
