import Foundation
import Testing
@testable import RemoteBuddy

@Suite("Script command runner")
struct ScriptCommandRunnerTests {
    private func makeTempScript(contents: String, executable: Bool = true) throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("remote-buddy-script-runner-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let scriptURL = directory.appendingPathComponent("script.sh")
        try contents.write(to: scriptURL, atomically: true, encoding: .utf8)
        let mode: Int = executable ? 0o755 : 0o644
        try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: scriptURL.path)
        return scriptURL
    }

    @Test func validatesAbsoluteFilesAndDirectories() throws {
        let script = try makeTempScript(contents: "#!/bin/sh\nexit 0\n")
        let directory = script.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: directory) }

        #expect(CustomScriptPathPolicy.validatedPath(from: script.path) == script.path)
        #expect(CustomScriptPathPolicy.validatedPath(from: " \(script.path) ") == script.path)
        #expect(CustomScriptPathPolicy.validatedPath(from: directory.path) == directory.path)
        #expect(CustomScriptPathPolicy.validatedPath(from: "not/absolute.sh") == nil)
        #expect(CustomScriptPathPolicy.validatedPath(from: "") == nil)
    }

    @Test func resolvesDirectoryEntryScript() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("remote-buddy-script-dir-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        #expect(CustomScriptPathPolicy.resolvedExecutable(from: directory.path) == nil)
        #expect(ScriptCommandRunner.runSynchronously(path: directory.path, timeout: 2)
            == .failure(.missingDirectoryEntry))

        let entry = directory.appendingPathComponent("run.sh")
        try "#!/bin/sh\nexit 0\n".write(to: entry, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: entry.path)

        let resolved = CustomScriptPathPolicy.resolvedExecutable(from: directory.path)
        #expect(resolved?.executable == entry.path)
        #expect(resolved?.workingDirectory == directory.path)
        #expect(ScriptCommandRunner.runSynchronously(path: directory.path, timeout: 5) == .success)
    }

    @Test func runsSuccessfulExecutableScript() throws {
        let script = try makeTempScript(contents: "#!/bin/sh\nexit 0\n")
        defer { try? FileManager.default.removeItem(at: script.deletingLastPathComponent()) }

        let result = ScriptCommandRunner.runSynchronously(path: script.path, timeout: 5)
        #expect(result == .success)
    }

    @Test func reportsNonZeroExitWithOutputTail() throws {
        let script = try makeTempScript(contents: "#!/bin/sh\necho boom >&2\nexit 7\n")
        defer { try? FileManager.default.removeItem(at: script.deletingLastPathComponent()) }

        let result = ScriptCommandRunner.runSynchronously(path: script.path, timeout: 5)
        guard case let .failure(.nonZeroExit(code, output)) = result else {
            Issue.record("expected nonZeroExit, got \(result)")
            return
        }
        #expect(code == 7)
        #expect(output == "boom")
    }

    @Test func reportsMissingExecuteBit() throws {
        let script = try makeTempScript(contents: "#!/bin/sh\nexit 0\n", executable: false)
        defer { try? FileManager.default.removeItem(at: script.deletingLastPathComponent()) }

        let result = ScriptCommandRunner.runSynchronously(path: script.path, timeout: 5)
        #expect(result == .failure(.notExecutable))
    }

    @Test func reportsTimeout() throws {
        let script = try makeTempScript(contents: "#!/bin/sh\nsleep 5\n")
        defer { try? FileManager.default.removeItem(at: script.deletingLastPathComponent()) }

        let result = ScriptCommandRunner.runSynchronously(path: script.path, timeout: 1)
        #expect(result == .failure(.timedOut))
    }

    @Test @MainActor func localizedFailureDetailsArePresent() {
        let store = LocalizationStore(settings: AppSettings(defaults: EphemeralUserDefaults()))
        store.select(.english)
        #expect(ScriptCommandFailureReason.invalidPath.localizedDetail(using: store)
            .contains("invalid"))
        #expect(ScriptCommandFailureReason.missingDirectoryEntry.localizedDetail(using: store)
            .contains("entry"))
        #expect(ScriptCommandFailureReason.notExecutable.localizedDetail(using: store)
            .contains("chmod"))
        #expect(ScriptCommandFailureReason.nonZeroExit(code: 3, output: "nope")
            .localizedDetail(using: store).contains("3"))
        #expect(ScriptCommandFailureReason.nonZeroExit(code: 3, output: "nope")
            .localizedDetail(using: store).contains("nope"))
    }
}
