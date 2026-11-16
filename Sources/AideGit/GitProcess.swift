import Foundation
import AideCore

/// Output of one git invocation.
struct GitOutput: Sendable {
    var stdout: Data
    var stderr: String
    var exitCode: Int32
    var text: String { String(decoding: stdout, as: UTF8.self) }
}

/// Locates the git executable once per process.
enum GitExecutable {
    static let url: URL? = locate()

    private static func locate() -> URL? {
        let fm = FileManager.default
        // Prefer a real binary; /usr/bin/git is an xcrun shim that prompts to install the
        // command line tools when they are missing, so it only wins when the tools exist.
        for path in ["/opt/homebrew/bin/git", "/usr/local/bin/git"] where fm.isExecutableFile(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        let developerDirs = ["/Library/Developer/CommandLineTools", "/Applications/Xcode.app/Contents/Developer"]
        if fm.isExecutableFile(atPath: "/usr/bin/git"),
           developerDirs.contains(where: { fm.fileExists(atPath: $0) }) || ProcessInfo.processInfo.environment["DEVELOPER_DIR"] != nil {
            return URL(fileURLWithPath: "/usr/bin/git")
        }
        if fm.isExecutableFile(atPath: "/usr/bin/xcrun") {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
            p.arguments = ["--find", "git"]
            let out = Pipe()
            p.standardOutput = out
            p.standardError = FileHandle.nullDevice
            p.standardInput = FileHandle.nullDevice
            if (try? p.run()) != nil {
                let data = out.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                let path = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                if p.terminationStatus == 0, !path.isEmpty, fm.isExecutableFile(atPath: path) {
                    return URL(fileURLWithPath: path)
                }
            }
        }
        if fm.isExecutableFile(atPath: "/usr/bin/git") { return URL(fileURLWithPath: "/usr/bin/git") }
        return nil
    }
}

/// Runs git commands. Stdout and stderr are drained concurrently so large outputs can't deadlock.
enum GitRunner {
    /// Options placed before the subcommand on every invocation.
    static let globalArguments = [
        "--no-pager", "--literal-pathspecs",
        "-c", "core.quotepath=false",
        "-c", "color.ui=false",
        "-c", "log.showSignature=false",
    ]

    static var environment: [String: String] {
        var env = ProcessInfo.processInfo.environment
        for key in ["GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_OBJECT_DIRECTORY", "GIT_PREFIX", "GIT_EXTERNAL_DIFF"] {
            env.removeValue(forKey: key)
        }
        env["GIT_OPTIONAL_LOCKS"] = "0"
        env["LC_ALL"] = "C"
        env["GIT_PAGER"] = "cat"
        env["PAGER"] = "cat"
        env["GIT_TERMINAL_PROMPT"] = "0"
        env["GIT_NO_REPLACE_OBJECTS"] = "1"
        return env
    }

    /// Holds the running process so a cancelled task can terminate it.
    final class ProcessBox: @unchecked Sendable {
        private let lock = NSLock()
        private var process: Process?
        private var cancelled = false
        func set(_ p: Process) -> Bool {
            lock.lock(); defer { lock.unlock() }
            process = p
            return !cancelled
        }
        var isCancelled: Bool {
            lock.lock(); defer { lock.unlock() }
            return cancelled
        }
        func cancel() {
            lock.lock(); defer { lock.unlock() }
            cancelled = true
            if let p = process, p.isRunning { p.terminate() }
        }
    }

    /// Synchronous run; blocks the calling thread. Never throws for a non-zero exit.
    static func runSync(_ arguments: [String], in directory: URL, box: ProcessBox? = nil) throws -> GitOutput {
        guard let git = GitExecutable.url else { throw GitError.gitNotFound }
        let p = Process()
        p.executableURL = git
        p.arguments = globalArguments + arguments
        p.currentDirectoryURL = directory
        p.environment = environment
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        p.standardInput = FileHandle.nullDevice

        if let box, !box.set(p) { throw CancellationError() }
        do {
            try p.run()
        } catch {
            throw GitError.commandFailed(command: arguments.first ?? "", exitCode: -1, stderr: error.localizedDescription)
        }

        let errBuffer = DataBuffer()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            errBuffer.data = err.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        let stdout = out.fileHandleForReading.readDataToEndOfFile()
        group.wait()
        p.waitUntilExit()
        try? out.fileHandleForReading.close()
        try? err.fileHandleForReading.close()

        if let box, box.isCancelled { throw CancellationError() }
        return GitOutput(stdout: stdout, stderr: String(decoding: errBuffer.data, as: UTF8.self), exitCode: p.terminationStatus)
    }

    /// Runs git on a background queue; terminates the process if the task is cancelled.
    static func run(_ arguments: [String], in directory: URL) async throws -> GitOutput {
        try Task.checkCancellation()
        let box = ProcessBox()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<GitOutput, Error>) in
                DispatchQueue.global(qos: .userInitiated).async {
                    do { cont.resume(returning: try runSync(arguments, in: directory, box: box)) } catch { cont.resume(throwing: error) }
                }
            }
        } onCancel: {
            box.cancel()
        }
    }

    /// Runs git and throws `GitError.commandFailed` unless the exit code is allowed.
    static func check(_ arguments: [String], in directory: URL, allowedExitCodes: Set<Int32> = [0]) async throws -> GitOutput {
        let o = try await run(arguments, in: directory)
        guard allowedExitCodes.contains(o.exitCode) else { throw failure(arguments, o) }
        return o
    }

    static func failure(_ arguments: [String], _ o: GitOutput) -> GitError {
        .commandFailed(command: arguments.joined(separator: " "), exitCode: o.exitCode,
                       stderr: o.stderr.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

private final class DataBuffer: @unchecked Sendable {
    var data = Data()
}
