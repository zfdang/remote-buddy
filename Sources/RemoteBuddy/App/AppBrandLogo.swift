import AppKit
import Foundation

enum AppBrandLogo {
    static let resourceName = "AppBrandLogo"

    @MainActor
    static func image(
        in resourceBundle: Bundle = RemoteBuddyResourceBundle.mainOrDevelopment,
        fallback: () -> NSImage = {
            NSApplication.shared.applicationIconImage ?? NSImage(size: NSSize(width: 512, height: 512))
        }
    ) -> NSImage {
        guard let url = resourceBundle.url(forResource: resourceName, withExtension: "png"),
              let image = NSImage(contentsOf: url)
        else {
            return fallback()
        }
        return image
    }
}
