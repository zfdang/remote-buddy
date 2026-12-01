import AppKit
import Testing
@testable import RemoteBuddy

@Suite("App icon catalog")
struct AppIconCatalogTests {
    @Test @MainActor func liveCatalogLoadsFramelessBrandLogoWithTransparentCorners() throws {
        let bundle = RemoteBuddyResourceBundle.mainOrDevelopment
        let catalog = AppIconCatalog.live(resourceBundle: bundle)
        let brandLogo = catalog.brandLogoImage

        #expect(brandLogo.size.width > 0)
        #expect(brandLogo.size.height > 0)

        let helperLogo = AppIconCatalog.brandLogoImage(resourceBundle: bundle)
        #expect(helperLogo.tiffRepresentation == brandLogo.tiffRepresentation)

        let tiffData = try #require(brandLogo.tiffRepresentation)
        let bitmap = try #require(NSBitmapImageRep(data: tiffData))
        let width = bitmap.pixelsWide
        let height = bitmap.pixelsHigh
        #expect(width == 512)
        #expect(height == 512)

        for (x, y) in [(0, 0), (width - 1, 0), (0, height - 1), (width - 1, height - 1)] {
            let corner = try #require(bitmap.colorAt(x: x, y: y))
            #expect(corner.alphaComponent == 0)
        }

        let center = try #require(bitmap.colorAt(x: width / 2, y: height / 2))
        #expect(center.alphaComponent > 0.9)
    }

    @Test func catalogFallsBackToStandardImageWhenBrandLogoIsOmitted() {
        let standard = NSImage(size: NSSize(width: 64, height: 64))
        let fallbackCatalog = AppIconCatalog(standardImage: standard)
        #expect(fallbackCatalog.brandLogoImage === standard)

        let brand = NSImage(size: NSSize(width: 128, height: 128))
        let customCatalog = AppIconCatalog(standardImage: standard, brandLogoImage: brand)
        #expect(customCatalog.brandLogoImage === brand)
        #expect(customCatalog.image(for: .standard) === standard)
    }
}
