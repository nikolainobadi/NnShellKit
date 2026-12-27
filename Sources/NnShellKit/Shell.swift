//
//  Shell.swift
//  NnShellKit
//
//  Created by Nikolai Nobadi on 8/16/25.
//

/// A protocol defining the interface for executing shell commands.
public protocol Shell: Sendable {
    /// Executes a bash command string.
    ///
    /// This method runs the command through `/bin/bash -c`, enabling the use of
    /// bash features like pipes, redirects, environment variables, and command chaining.
    ///
    /// The command's stdin is the null device, so any read gets end of input immediately and the
    /// command never reads from or configures the terminal through stdin. A command that opens
    /// `/dev/tty` directly can still be suspended by job control: prefer its non-interactive
    /// options and set a timeout.
    ///
    /// - Parameter command: The bash command string to execute.
    /// - Returns: The trimmed output from the command's stdout and stderr.
    /// - Throws: `ShellError.failed` if the command returns a non-zero exit code.
    @discardableResult
    func bash(_ command: String) throws -> String
    
    /// Executes a program with the specified arguments.
    ///
    /// The command's stdin is the null device, so any read gets end of input immediately and the
    /// command never reads from or configures the terminal through stdin. A command that opens
    /// `/dev/tty` directly can still be suspended by job control: prefer its non-interactive
    /// options and set a timeout.
    ///
    /// - Parameters:
    ///   - program: The absolute path to the program to execute.
    ///   - args: An array of arguments to pass to the program.
    /// - Returns: The trimmed output from the command's stdout and stderr.
    /// - Throws: `ShellError.failed` if the command returns a non-zero exit code.
    @discardableResult
    func run(_ program: String, args: [String]) throws -> String

    /// Executes a bash command string, passing each line of its output to `onLine`.
    ///
    /// Behaves like `bash(_:)` in every other way. See `run(_:args:onLine:)` for how lines are delivered.
    ///
    /// - Parameters:
    ///   - command: The bash command string to execute.
    ///   - onLine: Called with each line of the command's stdout and stderr.
    /// - Returns: The trimmed output from the command's stdout and stderr.
    /// - Throws: `ShellError.failed` if the command returns a non-zero exit code.
    @discardableResult
    func bash(_ command: String, onLine: @escaping @Sendable (String) -> Void) throws -> String

    /// Executes a program, passing each line of its output to `onLine`.
    ///
    /// Behaves like `run(_:args:)` in every other way.
    ///
    /// `NnShell` delivers each line as it arrives. A type that uses the default implementation
    /// delivers its lines only after the command ends.
    ///
    /// Lines arrive in output order, one at a time, and may arrive on a background thread. Commands
    /// running in parallel deliver independently, so a callback they share must be thread-safe. The
    /// line ending (`\n` or `\r\n`) is removed and nothing else is trimmed. Blank lines are kept, and
    /// an unfinished last line is delivered too.
    ///
    /// No callback runs after this method returns or throws. To keep that promise, it waits for a
    /// callback that is still running, even past a timeout. A slow callback also slows reading of
    /// the command's output.
    ///
    /// - Parameters:
    ///   - program: The absolute path to the program to execute.
    ///   - args: An array of arguments to pass to the program.
    ///   - onLine: Called with each line of the program's stdout and stderr.
    /// - Returns: The trimmed output from the command's stdout and stderr.
    /// - Throws: `ShellError.failed` if the command returns a non-zero exit code.
    @discardableResult
    func run(_ program: String, args: [String], onLine: @escaping @Sendable (String) -> Void) throws -> String

    /// Executes a program with the specified arguments, streaming output directly to stdout/stderr.
    ///
    /// This method runs the program and pipes its output directly to the console in real-time,
    /// making it ideal for long-running commands, build scripts, or any operation where you
    /// want to see progress as it happens. Unlike `run(_:args:)`, this method does not capture
    /// or return the output.
    ///
    /// - Parameters:
    ///   - program: The absolute path to the program to execute.
    ///   - args: An array of arguments to pass to the program.
    /// - Throws: `ShellError.failed` if the command returns a non-zero exit code.
    ///
    /// - Note: This method waits indefinitely for the command to complete and does not support timeouts.
    ///
    /// - Important: The command inherits this process's stdin and runs in its own process group,
    ///   so a command that reads from or configures the terminal is suspended by job control and
    ///   never returns. Run terminal-aware tools, such as the `claude` CLI, through `run(_:args:)`
    ///   or `bash(_:)` instead.
    func runAndPrint(_ program: String, args: [String]) throws

    /// Executes a bash command string, streaming output directly to stdout/stderr.
    ///
    /// This method runs the command through `/bin/bash -c` and pipes its output directly to
    /// the console in real-time. It enables the use of bash features like pipes, redirects,
    /// environment variables, and command chaining while showing progress as it happens.
    ///
    /// - Parameter command: The bash command string to execute.
    /// - Throws: `ShellError.failed` if the command returns a non-zero exit code.
    ///
    /// - Note: This method waits indefinitely for the command to complete and does not support timeouts.
    ///
    /// - Important: The command inherits this process's stdin and runs in its own process group,
    ///   so a command that reads from or configures the terminal is suspended by job control and
    ///   never returns. Run terminal-aware tools, such as the `claude` CLI, through `run(_:args:)`
    ///   or `bash(_:)` instead.
    func runAndPrint(bash command: String) throws
}

// MARK: - Default Line Delivery
public extension Shell {
    /// Runs `bash(_:)`, then passes each line of the returned output to `onLine`.
    ///
    /// Lines are delivered only after the command ends. When it throws `ShellError.failed`, the lines
    /// of the error's output are delivered before the error is rethrown.
    @discardableResult
    func bash(_ command: String, onLine: @escaping @Sendable (String) -> Void) throws -> String {
        do {
            let output = try bash(command)
            LineDelivery.replay(output, onLine: onLine)
            return output
        } catch let error as ShellError {
            LineDelivery.replay(error, onLine: onLine)
            throw error
        }
    }

    /// Runs `run(_:args:)`, then passes each line of the returned output to `onLine`.
    ///
    /// Lines are delivered only after the command ends. When it throws `ShellError.failed`, the lines
    /// of the error's output are delivered before the error is rethrown.
    @discardableResult
    func run(_ program: String, args: [String], onLine: @escaping @Sendable (String) -> Void) throws -> String {
        do {
            let output = try run(program, args: args)
            LineDelivery.replay(output, onLine: onLine)
            return output
        } catch let error as ShellError {
            LineDelivery.replay(error, onLine: onLine)
            throw error
        }
    }
}
