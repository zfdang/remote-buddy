import AppKit
import RemoteHIDHelperSupport
import SwiftUI

struct HIDHelperAuthorizationHelp: View {
    @EnvironmentObject private var localization: LocalizationStore
    @State private var copied = false

    static let helperURL = URL(fileURLWithPath: RemoteHIDHelper.installedHelperBundlePath)
    static var directoryPath: String { helperURL.deletingLastPathComponent().path + "/" }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(localization.text("settings.hid_helper.finder")) {
                AppLogger.shared.write("PERMISSION_HELPER action=reveal_helper_in_finder source=inline_help")
                NSWorkspace.shared.activateFileViewerSelecting([Self.helperURL])
            }
            .buttonStyle(.link)

            DisclosureGroup(localization.text("settings.hid_helper.manual")) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(localization.text("settings.hid_helper.manual.open"))
                    HStack {
                        Text(verbatim: Self.directoryPath)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                        Button(localization.text(copied ? "common.status.copied" : "settings.hid_helper.copy_path")) {
                            let board = NSPasteboard.general
                            board.clearContents()
                            copied = board.setString(Self.directoryPath, forType: .string)
                        }
                        .controlSize(.small)
                        .task(id: copied) {
                            guard copied else { return }
                            try? await Task.sleep(for: .seconds(2))
                            copied = false
                        }
                    }
                    Text(localization.text("settings.hid_helper.manual.finish"))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)
            }
        }
        .font(.callout)
    }
}
