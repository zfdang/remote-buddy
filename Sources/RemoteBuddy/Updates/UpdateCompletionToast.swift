import SwiftUI

private struct UpdateCompletionHeaderDividerAnchorKey: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }

    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        if let next = nextValue() {
            value = next
        }
    }
}

extension View {
    func reportUpdateCompletionHeaderDivider() -> some View {
        anchorPreference(key: UpdateCompletionHeaderDividerAnchorKey.self, value: .bounds) { $0 }
    }
}

private struct DismissUpdateCompletionToastKey: EnvironmentKey {
    static let defaultValue: @MainActor @Sendable () -> Void = {}
}

extension EnvironmentValues {
    var dismissUpdateCompletionToast: @MainActor @Sendable () -> Void {
        get { self[DismissUpdateCompletionToastKey.self] }
        set { self[DismissUpdateCompletionToastKey.self] = newValue }
    }
}

/// A passive completion notice shared by the main window and isolated previews.
struct UpdateCompletionToast: ViewModifier {
    @EnvironmentObject private var localization: LocalizationStore
    @Environment(\.colorScheme) private var colorScheme
    @State private var showsUpdateCompletion = true
    let version: String?
    var contentLeadingInset: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .environment(\.dismissUpdateCompletionToast) {
                guard showsUpdateCompletion else { return }
                withAnimation(.easeOut(duration: 0.2)) {
                    showsUpdateCompletion = false
                }
            }
            .overlayPreferenceValue(UpdateCompletionHeaderDividerAnchorKey.self) { anchor in
                if showsUpdateCompletion, let version {
                    GeometryReader { proxy in
                        let topSafeArea = proxy.safeAreaInsets.top
                        let dividerY = anchor.map { proxy[$0].minY } ?? 0
                        if dividerY > 0 {
                            let bandHeight = topSafeArea + dividerY
                            toastCard(version: version)
                                .frame(maxWidth: .infinity)
                                .frame(height: bandHeight, alignment: .center)
                                .offset(y: -topSafeArea)
                        } else {
                            toastCard(version: version)
                                .padding(.top, 8)
                                .frame(maxWidth: .infinity, alignment: .top)
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.leading, contentLeadingInset)
                    .allowsHitTesting(false)
                    .accessibilityElement(children: .combine)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            .task {
                guard version != nil else { return }
                do { try await Task.sleep(for: .seconds(6)) } catch { return }
                withAnimation(.easeOut(duration: 0.25)) {
                    showsUpdateCompletion = false
                }
            }
    }

    private func toastCard(version: String) -> some View {
        HStack(spacing: 9) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(AppTheme.successAccent(for: colorScheme))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(localization.text("update.completed.title"))
                    .font(.subheadline.weight(.semibold))
                Text(String(format: localization.text("update.completed.message"),
                            locale: localization.locale, arguments: [version]))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 7)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: AppTheme.nestedCornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: AppTheme.nestedCornerRadius, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.5))
        )
        .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
    }
}
