import AppKit
import ClipboardSnapshotSupport
import os

enum ClipboardSnapshotClient {
    private enum ConnectionFailure: Error { case unexpectedProxy }

    static func readGeneralClipboard(
        bundleURL: URL = Bundle.main.bundleURL,
        logger: (String) -> Void = AppLogger.shared.write
    ) -> ClipboardSnapshot.Contents? {
        let serviceURL = bundleURL.appendingPathComponent(
            "Contents/XPCServices/ClipboardSnapshotService.xpc", isDirectory: true
        )
        guard FileManager.default.fileExists(atPath: serviceURL.path) else {
            logger("COMMON_PHRASES XPC failed reason=service_missing")
            return nil
        }
        guard let requirement = ClipboardSnapshot.peerRequirement(at: serviceURL) else {
            logger("COMMON_PHRASES XPC failed reason=peer_requirement_unavailable")
            return nil
        }
        let connection = NSXPCConnection(serviceName: ClipboardSnapshot.serviceIdentifier)
        connection.setCodeSigningRequirement(requirement)
        connection.remoteObjectInterface = NSXPCInterface(with: ClipboardSnapshotService.self)
        connection.resume()
        defer { connection.invalidate() }

        return awaitSnapshot(timeout: ClipboardSnapshot.clientTimeout, logger: logger) { reply in
            guard let service = connection.remoteObjectProxyWithErrorHandler({ reply(.failure($0)) })
                as? ClipboardSnapshotService else {
                reply(.failure(ConnectionFailure.unexpectedProxy))
                return
            }
            service.snapshot { reply(.success($0)) }
        }
    }

    static func awaitSnapshot(
        timeout: TimeInterval,
        logger: (String) -> Void,
        sendRequest: (@escaping @Sendable (Result<Data?, Error>) -> Void) -> Void
    ) -> ClipboardSnapshot.Contents? {
        let signal = DispatchSemaphore(value: 0)
        let response = OSAllocatedUnfairLock<Result<Data?, Error>?>(initialState: nil)
        sendRequest { result in
            let accepted = response.withLock { response in
                guard response == nil else { return false }
                response = result
                return true
            }
            if accepted { signal.signal() }
        }
        guard signal.wait(timeout: .now() + timeout) == .success,
              let result = response.withLock({ $0 }) else {
            logger("COMMON_PHRASES XPC failed reason=timeout")
            return nil
        }
        switch result {
        case .success(nil):
            return nil
        case .success(let data?):
            do {
                return try PropertyListDecoder().decode(ClipboardSnapshot.Contents.self, from: data)
            } catch {
                logger("COMMON_PHRASES XPC failed reason=invalid_response")
                return nil
            }
        case .failure(let error):
            logger("COMMON_PHRASES XPC failed reason=connection_error " + AppLogger.errorFields(error))
            return nil
        }
    }
}
