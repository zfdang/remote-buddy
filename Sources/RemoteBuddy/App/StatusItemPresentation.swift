import AppKit
import Combine

enum StatusItemIconStyle: String, CaseIterable, Identifiable {
    case buddy
    case remote
    case microphone
    case waveform

    var id: Self { self }

    private static let resourceDirectory = "MenuBarIcons"
    private static let canvas = NSSize(width: 22, height: 22)

    func title(for locale: Locale, in bundle: Bundle = RemoteBuddyResourceBundle.mainOrDevelopment) -> String {
        let languages = locale.identifier == AppLanguage.simplifiedChinese.rawValue ? ["chs", "eng"] : ["eng"]
        for language in languages {
            guard let url = bundle.url(forResource: "\(rawValue).\(language)", withExtension: "txt",
                                       subdirectory: Self.resourceDirectory),
                  let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let title = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !title.isEmpty { return title }
        }
        return rawValue.capitalized
    }

    @MainActor
    func templateImage(in bundle: Bundle = RemoteBuddyResourceBundle.mainOrDevelopment) -> NSImage? {
        let image = NSImage(size: Self.canvas)
        for suffix in ["", "@2x"] {
            guard let url = bundle.url(forResource: rawValue + suffix, withExtension: "png", subdirectory: Self.resourceDirectory),
                  let data = try? Data(contentsOf: url),
                  let bitmap = NSBitmapImageRep(data: data) else { continue }
            bitmap.size = Self.canvas
            image.addRepresentation(bitmap)
        }
        guard !image.representations.isEmpty else { return nil }
        image.isTemplate = true
        return image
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
                ?? NSImage(systemSymbolName: "mic", accessibilityDescription: description)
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
        let baseArtwork = StatusItemIconStyle.buddy.templateImage()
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
