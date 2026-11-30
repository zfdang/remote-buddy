import Foundation

enum CustomScriptPathPolicy {
    /// Preferred entry scripts when the mapped path is a directory.
    static let directoryEntryNames = [
        "run.sh", "run", "main.sh", "main", "start.sh", "start",
    ]

    static func normalizedInput(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Expands `~`, requires an absolute path to an existing readable file or directory.
    static func validatedPath(from raw: String?) -> String? {
        guard let trimmed = normalizedInput(raw) else { return nil }
        let expanded = (trimmed as NSString).expandingTildeInPath
        guard expanded.hasPrefix("/") else { return nil }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: expanded, isDirectory: &isDirectory)
        else { return nil }
        if isDirectory.boolValue {
            guard FileManager.default.isReadableFile(atPath: expanded) else { return nil }
            return (expanded as NSString).standardizingPath
        }
        guard FileManager.default.isReadableFile(atPath: expanded) else { return nil }
        return (expanded as NSString).standardizingPath
    }

    /// Resolves a mapped path to the executable that should be launched.
    /// - File path: the file itself.
    /// - Directory path: first existing entry among `directoryEntryNames`.
    static func resolvedExecutable(from raw: String?) -> (executable: String, workingDirectory: String)? {
        guard let validated = validatedPath(from: raw) else { return nil }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: validated, isDirectory: &isDirectory)
        else { return nil }
        if isDirectory.boolValue {
            for name in directoryEntryNames {
                let candidate = (validated as NSString).appendingPathComponent(name)
                var candidateIsDirectory: ObjCBool = false
                guard FileManager.default.fileExists(atPath: candidate, isDirectory: &candidateIsDirectory),
                      !candidateIsDirectory.boolValue
                else { continue }
                return (candidate, validated)
            }
            return nil
        }
        return (validated, (validated as NSString).deletingLastPathComponent)
    }

    static func summaryLabel(for raw: String?) -> String? {
        guard let path = validatedPath(from: raw) ?? normalizedInput(raw) else { return nil }
        return (path as NSString).lastPathComponent
    }
}

enum ScriptCommandFailureReason: Equatable, Sendable {
    case invalidPath
    case missingDirectoryEntry
    case notExecutable
    case launchFailed
    case nonZeroExit(code: Int32, output: String?)
    case timedOut

    func localizedDetail(using snapshot: LocalizationSnapshot) -> String {
        switch self {
        case .invalidPath:
            return snapshot.text("run_script.failure.invalid_path")
        case .missingDirectoryEntry:
            return snapshot.text("run_script.failure.missing_directory_entry")
        case .notExecutable:
            return snapshot.text("run_script.failure.not_executable")
        case .launchFailed:
            return snapshot.text("run_script.failure.launch_failed")
        case .timedOut:
            return snapshot.text("run_script.failure.timed_out")
        case let .nonZeroExit(code, output):
            let base = String(
                format: snapshot.text("run_script.failure.exit_code"),
                locale: snapshot.locale,
                arguments: [String(code)]
            )
            guard let output, !output.isEmpty else { return base }
            return "\(base)\n\(output)"
        }
    }

    @MainActor
    func localizedDetail(using localization: LocalizationStore) -> String {
        localizedDetail(using: localization.snapshot)
    }
}

enum ScriptCommandResult: Equatable, Sendable {
    case success
    case failure(ScriptCommandFailureReason)
}

enum ScriptCommandRunner {
    static let defaultTimeout: TimeInterval = 60

    /// Starts the script asynchronously. Returns `false` only when the path is invalid
    /// or the process could not be launched; otherwise returns `true` and reports the
    /// final outcome through `completion`.
    @discardableResult
    static func run(
        path: String?,
        timeout: TimeInterval = defaultTimeout,
        completion: @escaping @Sendable (ScriptCommandResult) -> Void
    ) -> Bool {
        guard CustomScriptPathPolicy.validatedPath(from: path) != nil else {
            completion(.failure(.invalidPath))
            return false
        }
        guard let resolved = CustomScriptPathPolicy.resolvedExecutable(from: path) else {
            completion(.failure(.missingDirectoryEntry))
            return false
        }
        guard FileManager.default.isExecutableFile(atPath: resolved.executable) else {
            completion(.failure(.notExecutable))
            return false
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: resolved.executable)
        process.arguments = []
        process.currentDirectoryURL = URL(fileURLWithPath: resolved.workingDirectory)
        process.standardInput = FileHandle.nullDevice

        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr

        let lock = NSLock()
        var finished = false
        let finish: @Sendable (ScriptCommandResult) -> Void = { result in
            lock.lock()
            defer { lock.unlock() }
            guard !finished else { return }
            finished = true
            completion(result)
        }

        process.terminationHandler = { proc in
            let output = Self.combinedTail(stdout: stdout, stderr: stderr)
            if proc.terminationReason == .uncaughtSignal {
                finish(.failure(.timedOut))
                return
            }
            let code = proc.terminationStatus
            if code == 0 {
                finish(.success)
            } else {
                finish(.failure(.nonZeroExit(code: code, output: output)))
            }
        }

        do {
            try process.run()
        } catch {
            AppLogger.shared.write(
                "SCRIPT ACTION launch_failed path=\((resolved.executable as NSString).lastPathComponent)"
            )
            finish(.failure(.launchFailed))
            return false
        }

        AppLogger.shared.write(
            "SCRIPT ACTION started path=\((resolved.executable as NSString).lastPathComponent)"
        )
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + max(timeout, 1)) {
            lock.lock()
            let alreadyFinished = finished
            lock.unlock()
            guard !alreadyFinished, process.isRunning else { return }
            process.terminate()
            // Give terminationHandler a moment; if it does not fire, report timeout.
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.5) {
                finish(.failure(.timedOut))
            }
        }
        return true
    }

    static func runSynchronously(
        path: String?,
        timeout: TimeInterval = defaultTimeout
    ) -> ScriptCommandResult {
        let semaphore = DispatchSemaphore(value: 0)
        var result: ScriptCommandResult = .failure(.launchFailed)
        let started = run(path: path, timeout: timeout) { final in
            result = final
            semaphore.signal()
        }
        if !started {
            // completion already invoked for validation/launch failures
            let waitResult = semaphore.wait(timeout: .now() + 1)
            if waitResult == .timedOut { return result }
            return result
        }
        _ = semaphore.wait(timeout: .now() + timeout + 2)
        return result
    }

    private static func combinedTail(stdout: Pipe, stderr: Pipe, maxLength: Int = 240) -> String? {
        let outData = stdout.fileHandleForReading.readDataToEndOfFile()
        let errData = stderr.fileHandleForReading.readDataToEndOfFile()
        let out = String(data: outData, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let err = String(data: errData, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let combined: String
        if !err.isEmpty, !out.isEmpty {
            combined = err
        } else if !err.isEmpty {
            combined = err
        } else {
            combined = out
        }
        guard !combined.isEmpty else { return nil }
        let lastLine = combined.split(whereSeparator: \.isNewline).last.map(String.init) ?? combined
        if lastLine.count <= maxLength { return lastLine }
        return String(lastLine.suffix(maxLength))
    }
}
