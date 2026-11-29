import AppKit
import Combine

enum StatusItemIconStyle: String, CaseIterable, Identifiable {
    case remote
    case buddy
    case microphone
    case waveform

    var id: Self { self }
    var titleKey: String { "about.preferences.status_bar_icon_style.\(rawValue)" }

    private static let canvas = NSSize(width: 22, height: 22)

    @MainActor
    func templateImage() -> NSImage? {
        let image: NSImage?
        switch self {
        case .remote:
            image = Self.remoteImage()
        case .buddy:
            image = Self.buddyArtwork() ?? Self.symbolImage("mic")
        case .microphone:
            image = Self.symbolImage("mic")
        case .waveform:
            image = Self.symbolImage("waveform")
        }
        image?.isTemplate = true
        return image
    }

    @MainActor
    static func buddyArtwork() -> NSImage? {
        let resource = "StatusIconTemplate"
        let image = NSImage(named: NSImage.Name(resource))?.copy() as? NSImage
            ?? RemoteBuddyResourceBundle.mainOrDevelopment.url(forResource: resource, withExtension: "png")
                .flatMap(NSImage.init(contentsOf:))
        image?.size = canvas
        return image
    }

    @MainActor
    private static func symbolImage(_ name: String) -> NSImage? {
        guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 16, weight: .medium)) else { return nil }
        return NSImage(size: canvas, flipped: false) { rect in
            symbol.draw(in: NSRect(
                x: rect.midX - symbol.size.width / 2, y: rect.midY - symbol.size.height / 2,
                width: symbol.size.width, height: symbol.size.height
            ))
            return true
        }
    }

    @MainActor
    private static func remoteImage() -> NSImage {
        NSImage(size: canvas, flipped: false) { _ in
            let outline = NSBezierPath(roundedRect: NSRect(x: 6.2, y: 2.5, width: 9.6, height: 17),
                                       xRadius: 4.8, yRadius: 4.8)
            outline.windingRule = .evenOdd
            outline.appendOval(in: NSRect(x: 7.9, y: 11.4, width: 6.2, height: 6.2))
            outline.appendOval(in: NSRect(x: 10, y: 13.5, width: 2, height: 2))
            for x in [8.5, 11.7] {
                for y in [5.0, 8.2] {
                    outline.appendOval(in: NSRect(x: x, y: y, width: 1.8, height: 1.8))
                }
            }
            NSColor.black.setFill()
            outline.fill()
            return true
        }
    }
}

/// Presentation only: a connection is not proof that audio or input permissions are ready.
enum StatusItemPresentation: String, Equatable {
    case disconnected
    case connected
    case preparing
    case streaming

    var descriptionKey: String { "status_item.state.\(rawValue)" }

    static func resolve(physicalConnected: Bool, isStreaming: Bool, isPreparing: Bool = false) -> Self {
        guard physicalConnected else { return .disconnected }
        return isStreaming ? .streaming : (isPreparing ? .preparing : .connected)
    }

    @MainActor
    static func publisher(model: BridgeAppModel) -> AnyPublisher<Self, Never> {
        publisher(physicalConnected: model.$isConnected.eraseToAnyPublisher(),
            isStreaming: model.$isStreaming.eraseToAnyPublisher(),
            isPreparing: model.$applicationIntegrationStatus.map { $0?.isPreparingVoiceInput == true }.eraseToAnyPublisher())
    }

    static func publisher(physicalConnected: AnyPublisher<Bool, Never>,
                          isStreaming: AnyPublisher<Bool, Never>,
                          isPreparing: AnyPublisher<Bool, Never> = Just(false).eraseToAnyPublisher()) -> AnyPublisher<Self, Never> {
        physicalConnected.combineLatest(isStreaming, isPreparing)
            .map { resolve(physicalConnected: $0, isStreaming: $1, isPreparing: $2) }
            .removeDuplicates().eraseToAnyPublisher()
    }

    @MainActor
    func apply(to button: NSStatusBarButton, description: String, iconStyle: StatusItemIconStyle = .buddy) {
        let image: NSImage?
        if iconStyle != .buddy {
            image = iconStyle.templateImage() ?? StatusItemIconStyle.buddy.templateImage()
        } else if self == .streaming {
            image = Self.streamingStatusImage(description: description)
        } else if self == .preparing {
            let hourglass = NSImage(systemSymbolName: "hourglass", accessibilityDescription: description)
            hourglass?.isTemplate = true
            hourglass?.size = NSSize(width: 22, height: 22)
            image = hourglass
        } else {
            image = iconStyle.templateImage()
        }
        image?.accessibilityDescription = description
        button.image = image
        button.title = image == nil ? description : ""
        button.appearsDisabled = self == .disconnected
        button.toolTip = description
        button.setAccessibilityLabel(description)
    }

    @MainActor
    private static func streamingStatusImage(description: String) -> NSImage? {
        let baseArtwork = StatusItemIconStyle.buddyArtwork()
            ?? NSImage(systemSymbolName: "mic.fill", accessibilityDescription: description)
        guard let baseArtwork else { return nil }
        let canvasSize = NSSize(width: 22, height: 22)
        let rendered = NSImage(size: canvasSize, flipped: false) { rect in
            // Render the base silhouette using the active menu bar appearance so light/dark contrast
            // stays crisp, then overlay an untinted system-red dot as a live recording indicator.
            if let context = NSGraphicsContext.current?.cgContext {
                context.beginTransparencyLayer(auxiliaryInfo: nil)
                baseArtwork.draw(in: rect)
                NSColor.labelColor.setFill()
                rect.fill(using: .sourceAtop)
                context.endTransparencyLayer()
            } else {
                baseArtwork.draw(in: rect)
            }
            let dotRect = NSRect(x: 17.4, y: 17.4, width: 4.0, height: 4.0)
            NSColor.systemRed.setFill()
            NSBezierPath(ovalIn: dotRect).fill()
            return true
        }
        rendered.isTemplate = false
        return rendered
    }
}
