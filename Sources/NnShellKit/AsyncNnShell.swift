//
//  AsyncNnShell.swift
//  NnShellKit
//
//  Created by Nikolai Nobadi on 9/21/26.
//

/// A cancellable implementation of the AsyncShell protocol using Foundation's Process API.
///
/// AsyncNnShell captures both stdout and stderr output and throws errors for non-zero exit
/// codes, like `NnShell`. Cancelling the awaiting task sends `SIGTERM` to the command's whole
/// process group, escalating to `SIGKILL` for anything still alive after a grace period, so
/// no child or grandchild process outlives the cancellation.
///
/// Example usage:
/// ```swift
/// let shell = AsyncNnShell()
/// let task = Task { try await shell.bash("claude -p 'summarize the changelog'") }
///
/// task.cancel()  // terminates claude and anything it spawned
/// ```
public struct AsyncNnShell: AsyncShell {
    /// Tracks launched processes so `ChildProcesses.terminateAll(gracePeriod:)` can stop them.
    private let registry: ProcessGroupRegistry

    /// Creates a new instance of AsyncNnShell.
    public init() {
        self.init(registry: .shared)
    }

    /// Creates a shell that tracks its processes in `registry` instead of the shared one.
    init(registry: ProcessGroupRegistry) {
        self.registry = registry
    }

    /// Executes a bash command string.
    ///
    /// The command's stdin is the null device, so any read gets end of input immediately and the
    /// command never reads from or configures the terminal through stdin. A command that opens
    /// `/dev/tty` directly can still be suspended by job control: prefer its non-interactive
    /// options and cancel the task if it stalls.
    ///
    /// - Parameter command: The bash command string to execute.
    /// - Returns: The trimmed output from the command's stdout and stderr.
    /// - Throws: `ShellError.failed` if the command returns a non-zero exit code,
    ///   or `CancellationError` if the awaiting task is cancelled.
    @discardableResult
    public func bash(_ command: String) async throws -> String {
        try await run("/bin/bash", args: ["-c", command])
    }

    /// Executes a program with the specified arguments.
    ///
    /// The command's stdin is the null device, so any read gets end of input immediately and the
    /// command never reads from or configures the terminal through stdin. A command that opens
    /// `/dev/tty` directly can still be suspended by job control: prefer its non-interactive
    /// options and cancel the task if it stalls.
    ///
    /// - Parameters:
    ///   - program: The absolute path to the program to execute.
    ///   - args: An array of arguments to pass to the program.
    /// - Returns: The trimmed output from the command's stdout and stderr.
    /// - Throws: `ShellError.failed` if the command returns a non-zero exit code,
    ///   or `CancellationError` if the awaiting task is cancelled.
    @discardableResult
    public func run(_ program: String, args: [String]) async throws -> String {
        try await ProcessRunner(program: program, args: args, registry: registry).run()
    }
}

public extension AsyncNnShell {
    @discardableResult
    func bash(_ command: String, onLine: @escaping @Sendable (String) -> Void) async throws -> String {
        throw ShellError.failed(program: "/bin/bash", code: -1, output: "")
    }

    @discardableResult
    func run(_ program: String, args: [String], onLine: @escaping @Sendable (String) -> Void) async throws -> String {
        throw ShellError.failed(program: program, code: -1, output: "")
    }
}
