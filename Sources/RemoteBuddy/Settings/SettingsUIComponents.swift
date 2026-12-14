import AppKit
import Combine
import CoreBluetooth
import SwiftUI
import UniformTypeIdentifiers

enum AppTheme {
    static let contentPadding: CGFloat = 24
    static let outerCornerRadius: CGFloat = 20
    static let nestedCornerRadius: CGFloat = 12
    static let controlCornerRadius: CGFloat = 8
    static let leadingIconWidth: CGFloat = 28

    static let pageTitleFont: Font = .system(size: 22, weight: .semibold)
    static let sectionTitleFont: Font = .title3.weight(.semibold)
    static let cardTitleFont: Font = .subheadline.weight(.semibold)
    static let bodyFont: Font = .callout

    static func successAccent(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color(red: 0.36, green: 0.76, blue: 0.50)
            : Color(red: 0.14, green: 0.50, blue: 0.28)
    }

    static func warningAccent(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color(red: 0.92, green: 0.68, blue: 0.32)
            : Color(red: 0.68, green: 0.43, blue: 0.08)
    }

    static func errorAccent(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color(red: 0.94, green: 0.44, blue: 0.44)
            : Color(red: 0.72, green: 0.18, blue: 0.18)
    }

    static func overrideFillRGB(for colorScheme: ColorScheme) -> (red: Double, green: Double, blue: Double) {
        colorScheme == .dark
            ? (0.70, 0.30, 0.02)
            : (0.72, 0.31, 0.00)
    }

    static func overrideFill(for colorScheme: ColorScheme) -> Color {
        let rgb = overrideFillRGB(for: colorScheme)
        return Color(red: rgb.red, green: rgb.green, blue: rgb.blue)
    }
}

struct SettingsTitledSection<Content: View>: View {
    let title: String
    let content: Content

    init(title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(AppTheme.sectionTitleFont)
            GlassPanel { content.frame(maxWidth: .infinity, alignment: .leading) }
        }
    }
}

struct PageHeader: View {
    let title: String
    var linkTitle: String? = nil
    var linkDestination: URL? = nil
    var linkAccessibilityIdentifier: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title)
                .font(AppTheme.pageTitleFont)
            if let linkTitle, let linkDestination {
                if let linkAccessibilityIdentifier {
                    Link(destination: linkDestination) {
                        Text(linkTitle)
                            .font(.system(size: 13))
                    }
                    .accessibilityIdentifier(linkAccessibilityIdentifier)
                } else {
                    Link(destination: linkDestination) {
                        Text(linkTitle)
                            .font(.system(size: 13))
                    }
                }
            }
        }
    }
}

struct GlassPanel<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: AppTheme.outerCornerRadius, style: .continuous)
        if #available(macOS 26.0, *), SettingsVisualRenderingPolicy.usesNativeGlass {
            content
                .padding(16)
                .glassEffect(.regular, in: shape)
        } else if SettingsVisualRenderingPolicy.isScreenshotHarness {
            content
                .padding(16)
                .background(Color(nsColor: .controlBackgroundColor), in: shape)
                .overlay(
                    shape.stroke(
                        Color(nsColor: .separatorColor).opacity(0.45),
                        lineWidth: 1
                    )
                )
        } else {
            content
                .padding(16)
                .background(.regularMaterial, in: shape)
                .overlay(
                    shape.stroke(
                        Color(nsColor: .separatorColor).opacity(0.45),
                        lineWidth: 1
                    )
                )
        }
    }
}

/// 按型号目录给出的资源名加载真机图。资源名来自 `RemoteCatalog`，不在这里硬编码。
struct RemoteCatalogPhoto: View {
    @EnvironmentObject var localization: LocalizationStore
    let resourceName: String

    var body: some View {
        Group {
            if let url = RemoteBuddyResourceBundle.mainOrDevelopment.url(forResource: resourceName, withExtension: "png"),
               let photo = OnboardingImageCache.image(at: url) {
                Image(nsImage: photo)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            } else {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(.quaternary)
                    .overlay {
                        Image(systemName: "appletvremote")
                            .resizable()
                            .scaledToFit()
                            .foregroundStyle(.secondary)
                            .padding(20)
                            .accessibilityLabel(Text(localization.text("remote.device.illustration")))
                    }
            }
        }
    }
}

/// 型号目录里没有这个型号时的占位。
///
/// 关键：这里**不显示任何真机图**。App 内置每款遥控器的真机图与按键页，给未识别设备套上
/// 别款的图，界面就等于声称一台从未验证过的设备「已连接、能用」。
struct UnrecognizedRemotePhoto: View {
    @EnvironmentObject var localization: LocalizationStore
    var body: some View {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(.quaternary)
            .overlay {
                VStack(spacing: 6) {
                    Image(systemName: "questionmark.circle")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                    Text(localization.text("remote.device.model.unrecognized"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(8)
            }
    }
}
