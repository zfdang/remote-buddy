import AppKit
import ClipboardSnapshotSupport
import os

enum ClipboardSnapshotClient {
    private enum ConnectionFailure: Error { case unexpectedProxy }

    static func readGeneralClipboard(
        bundleURL: URL = Bundle.main.bundleURL,
        deadline: DispatchTime = .now() + 2,
        logger: (String) -> Void = AppLogger.shared.write
    ) -> ClipboardSnapshot.CaptureResult {
        guard DispatchTime.now() < deadline else { return .failed(.unavailable) }
        let serviceURL = bundleURL.appendingPathComponent(
            "Contents/XPCServices/ClipboardSnapshotService.xpc", isDirectory: true
        )
        guard FileManager.default.fileExists(atPath: serviceURL.path) else {
            logger("COMMON_PHRASES XPC failed reason=service_missing")
            return .failed(.unavailable)
        }
        guard let requirement = ClipboardSnapshot.peerRequirement(at: serviceURL) else {
            logger("COMMON_PHRASES XPC failed reason=peer_requirement_unavailable")
            return .failed(.unavailable)
        }
        let connection = NSXPCConnection(serviceName: ClipboardSnapshot.serviceIdentifier)
        connection.setCodeSigningRequirement(requirement)
        connection.remoteObjectInterface = NSXPCInterface(with: ClipboardSnapshotService.self)
        connection.resume()
        defer { connection.invalidate() }

        let now = DispatchTime.now()
        guard now < deadline else {
            logger("COMMON_PHRASES XPC failed reason=timeout")
            return .failed(.unavailable)
        }
        let remaining = Double(deadline.uptimeNanoseconds - now.uptimeNanoseconds) / 1_000_000_000
        return awaitSnapshot(timeout: min(remaining, ClipboardSnapshot.clientTimeout), logger: logger) { reply in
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
    ) -> ClipboardSnapshot.CaptureResult {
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
            return .failed(.unavailable)
        }
        switch result {
        case .success(nil):
            logger("COMMON_PHRASES XPC failed reason=empty_response")
            return .failed(.unavailable)
        case .success(let data?):
            do {
                let decoded = try PropertyListDecoder().decode(ClipboardSnapshot.CaptureResult.self, from: data)
                if case let .failed(reason) = decoded {
                    logger("COMMON_PHRASES XPC failed reason=\(reason.rawValue)")
                }
                return decoded
            } catch {
                logger("COMMON_PHRASES XPC failed reason=invalid_response")
                return .failed(.unavailable)
            }
        case .failure(let error):
            logger("COMMON_PHRASES XPC failed reason=connection_error " + AppLogger.errorFields(error))
            return .failed(.unavailable)
        }
    }
}
