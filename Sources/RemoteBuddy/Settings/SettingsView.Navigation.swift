import AppKit
import Combine
import CoreBluetooth
import SwiftUI
import UniformTypeIdentifiers

extension SettingsView {
    var sidebar: some View {
        VStack(spacing: 0) {
            WindowDragArea()
                .frame(height: SettingsPageBehavior.sidebarTopDragHeight)
                .accessibilityHidden(true)
            VStack(spacing: 6) {
                Image(nsImage: AppBrandLogo.image())
                    .resizable()
                    .scaledToFit()
                    .frame(width: 44, height: 44)
                Text(verbatim: localization.text("app.name"))
                    .multilineTextAlignment(.center)
                    .font(.system(size: 13, weight: .bold))
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 14)
            .padding(.bottom, 12)
            .accessibilityElement(children: .combine)

            Divider()
                .padding(.horizontal, 10)

            ViewThatFits(in: .vertical) {
                sidebarSectionList
                ScrollView(.vertical) {
                    sidebarSectionList
                }
                .scrollIndicators(.automatic)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private var sidebarSectionList: some View {
        VStack(spacing: 0) {
            ForEach(Array(SettingsPageBehavior.sidebarSectionGroups.enumerated()), id: \.offset) { index, sections in
                if index > 0 {
                    Divider().padding(.horizontal, 10).padding(.vertical, 6)
                }
                ForEach(sections) { section in sidebarButton(section) }
            }
        }
        .padding(.top, 6)
    }

    private func sidebarButton(_ section: SettingsSection) -> some View {
        let isSelected = (selectedSection == .commonPhrases ? .mapping : selectedSection) == section
        return Button {
            selectSection(section)
        } label: {
            VStack(spacing: 4) {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: section.systemImage)
                        .font(.system(size: 19, weight: .semibold))
                    if SettingsPageBehavior.showsUpdateBadge(
                        for: section,
                        hasUnseenUpdate: updateInformation.hasUnseenUpdate
                    ) {
                        Circle()
                            .fill(Color.red)
                            .frame(width: 7, height: 7)
                            .offset(x: 4, y: -3)
                            .accessibilityHidden(true)
                    }
                }
                Text(localization.text(section.titleKey))
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: 30)
                    .padding(.horizontal, 8)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
        .background(isSelected ? Color.accentColor.opacity(0.10) : Color.clear)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityValue(
            SettingsPageBehavior.showsUpdateBadge(
                for: section,
                hasUnseenUpdate: updateInformation.hasUnseenUpdate
            ) ? Text(localization.text("settings.update_badge.accessibility_value")) : Text("")
        )
    }

    func selectSection(_ section: SettingsSection) {
        selectedSection = section
        if SettingsPageBehavior.marksUpdateAsSeen(whenSelecting: section) {
            updateInformation.markAvailableUpdateSeen()
        }
    }

    @ViewBuilder
    var selectedPage: some View {
        switch SettingsPageBehavior.visibleSection(for: selectedSection) {
        case .connection:
            SettingsObservedPresentation(store: model.devicePresentation) {
                connectionPage
            }
        case .integration:
            integrationPage
        case .mapping:
            if let device = settings.selectedRemoteProfile,
               device.model.isAppleSiriRemote {
                settingsPage {
                    PageHeader(
                        title: localization.text("button_mapping.page.title"),
                        linkTitle: localization.text("button_mapping.faq_link"),
                        linkDestination: AppLinks.buttonMappingFAQ(for: localization.locale),
                        linkAccessibilityIdentifier: "button-mapping.faq-link"
                    )
                } content: {
                    Text(localization.text("button_mapping.unsupported_device"))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                mappingPage
            }
        case .commonPhrases:
            CommonPhraseSettingsView(
                store: model.commonPhraseStore,
                remoteModel: settings.selectedRemoteProfile?.model
            ) {
                selectSection(.mapping)
            }
        case .permissions:
            SettingsObservedPresentation(store: model.audioPresentation) {
                permissionsPage
            }
        case .general:
            SettingsObservedPresentation(store: model.devicePresentation) {
                SettingsObservedPresentation(store: model.audioPresentation) {
                    generalPage
                }
            }
        case .applicationIntegration:
            applicationIntegrationPage
        case .about:
            aboutPage
        }
    }

    func settingsPage<Header: View, Content: View>(
        contentPadding: CGFloat = AppTheme.contentPadding,
        @ViewBuilder header: () -> Header,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        VStack(spacing: 0) {
            header()
                .padding(.horizontal, AppTheme.contentPadding)
                .padding(.top, 12)
                .padding(.bottom, 14)
                .frame(maxWidth: .infinity, alignment: .leading)

            Divider()
                .reportUpdateCompletionHeaderDivider()

            ScrollView(.vertical) {
                content()
                    .padding(contentPadding)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .scrollIndicators(.automatic)
            .compatibilityScrollEdgeEffect()
        }
    }
}

/// Scopes `@ObservedObject` invalidation to a specific Settings section or control
/// instead of re-evaluating the entire `SettingsView` hierarchy.
struct SettingsObservedPresentation<Store: ObservableObject, Content: View>: View {
    @ObservedObject var store: Store
    private let content: () -> Content

    init(store: Store, @ViewBuilder content: @escaping () -> Content) {
        self.store = store
        self.content = content
    }

    var body: some View {
        content()
    }
}
