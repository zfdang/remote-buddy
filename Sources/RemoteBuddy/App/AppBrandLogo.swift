import AppKit
import Foundation

enum AppBrandLogo {
    static let resourceName = "AppBrandLogo"
    static let sponsorQRResourceName = "WeChatSponsorQR"
    static let alipaySponsorQRResourceName = "AlipaySponsorQR"

    @MainActor
    private static var cachedImage: NSImage?
    @MainActor
    private static var cachedSponsorQRImage: NSImage?
    @MainActor
    private static var cachedAlipaySponsorQRImage: NSImage?

    @MainActor
    static func image() -> NSImage {
        if let cachedImage {
            return cachedImage
        }
        let resolved = image(in: RemoteBuddyResourceBundle.mainOrDevelopment)
        cachedImage = resolved
        return resolved
    }

    @MainActor
    static func sponsorQRImage() -> NSImage? {
        if let cachedSponsorQRImage {
            return cachedSponsorQRImage
        }
        let resolved = sponsorQRImage(in: RemoteBuddyResourceBundle.mainOrDevelopment)
        cachedSponsorQRImage = resolved
        return resolved
    }

    @MainActor
    static func alipaySponsorQRImage() -> NSImage? {
        if let cachedAlipaySponsorQRImage {
            return cachedAlipaySponsorQRImage
        }
        let resolved = alipaySponsorQRImage(in: RemoteBuddyResourceBundle.mainOrDevelopment)
        cachedAlipaySponsorQRImage = resolved
        return resolved
    }

    @MainActor
    static func clearCache() {
        cachedImage = nil
        cachedSponsorQRImage = nil
        cachedAlipaySponsorQRImage = nil
    }

    @MainActor
    static func image(
        in resourceBundle: Bundle,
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

    @MainActor
    static func sponsorQRImage(in resourceBundle: Bundle) -> NSImage? {
        guard let url = resourceBundle.url(forResource: sponsorQRResourceName, withExtension: "png") else {
            return nil
        }
        return NSImage(contentsOf: url)
    }

    @MainActor
    static func alipaySponsorQRImage(in resourceBundle: Bundle) -> NSImage? {
        guard let url = resourceBundle.url(forResource: alipaySponsorQRResourceName, withExtension: "png") else {
            return nil
        }
        return NSImage(contentsOf: url)
    }
}
