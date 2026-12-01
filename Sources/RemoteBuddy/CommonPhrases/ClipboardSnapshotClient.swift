import AppKit
import ClipboardSnapshotSupport
import os

enum ClipboardSnapshotClient {
    static func readGeneralClipboard() -> ClipboardSnapshot.Contents? {
        let serviceURL = Bundle.main.bundleURL.appendingPathComponent(
            "Contents/XPCServices/ClipboardSnapshotService.xpc", isDirectory: true
        )
        guard let requirement = ClipboardSnapshot.peerRequirement(at: serviceURL) else { return nil }
        let connection = NSXPCConnection(serviceName: ClipboardSnapshot.serviceIdentifier)
        connection.setCodeSigningRequirement(requirement)
        connection.remoteObjectInterface = NSXPCInterface(with: ClipboardSnapshotService.self)
        connection.resume()
        defer { connection.invalidate() }

        let signal = DispatchSemaphore(value: 0)
        let response = OSAllocatedUnfairLock<Data?>(initialState: nil)
        guard let service = connection.remoteObjectProxyWithErrorHandler({ _ in signal.signal() })
            as? ClipboardSnapshotService else { return nil }
        service.snapshot { data in
            response.withLock { $0 = data }
            signal.signal()
        }
        guard signal.wait(timeout: .now() + ClipboardSnapshot.clientTimeout) == .success,
              let data = response.withLock({ $0 }) else { return nil }
        return try? PropertyListDecoder().decode(ClipboardSnapshot.Contents.self, from: data)
    }
}
