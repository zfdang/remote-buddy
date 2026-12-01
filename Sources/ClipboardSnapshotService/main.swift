import AppKit
import ClipboardSnapshotSupport
import os

private final class SnapshotReader: NSObject, ClipboardSnapshotService {
    private let queue = DispatchQueue(label: "RemoteBuddy.clipboard.snapshot.service", qos: .userInitiated)

    func snapshot(withReply reply: @escaping (Data?) -> Void) {
        nonisolated(unsafe) let reply = reply
        queue.async {
            let finished = OSAllocatedUnfairLock(initialState: false)
            let watchdog = DispatchSource.makeTimerSource(queue: .global(qos: .userInitiated))
            watchdog.schedule(deadline: .now() + ClipboardSnapshot.serviceTimeout)
            watchdog.setEventHandler {
                // A promised pasteboard read can block indefinitely. This process
                // has no app state, and launchd can start a fresh service next time.
                if !finished.withLock({ $0 }) { _exit(EXIT_FAILURE) }
            }
            watchdog.resume()
            let captureResult = ClipboardSnapshot.captureWithReason(.general)
            let data: Data? = {
                let encoder = PropertyListEncoder()
                encoder.outputFormat = .binary
                return try? encoder.encode(captureResult)
            }()
            finished.withLock { $0 = true }
            watchdog.cancel()
            reply(data)
        }
    }
}

private final class SnapshotListener: NSObject, NSXPCListenerDelegate {
    private let requirement: String
    private let reader = SnapshotReader()

    init(requirement: String) {
        self.requirement = requirement
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.setCodeSigningRequirement(requirement)
        connection.exportedInterface = NSXPCInterface(with: ClipboardSnapshotService.self)
        connection.exportedObject = reader
        connection.resume()
        return true
    }
}

let appURL = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
guard Bundle(url: appURL)?.bundleIdentifier == "com.zfdang.remote-buddy",
      let requirement = ClipboardSnapshot.peerRequirement(at: appURL)
else { exit(EXIT_FAILURE) }

let listener = NSXPCListener.service()
private let delegate = SnapshotListener(requirement: requirement)
listener.delegate = delegate
withExtendedLifetime(delegate) { listener.resume() }
