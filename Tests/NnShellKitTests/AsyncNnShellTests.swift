//
//  AsyncNnShellTests.swift
//  NnShellKitTests
//
//  Created by Nikolai Nobadi on 9/21/26.
//

import Testing
import Foundation
@testable import NnShellKit

struct AsyncNnShellTests {
    @Test
    func `Executes command and returns trimmed output`() async throws {
        let sut = makeSUT().sut
        let output = try await sut.run("/bin/echo", args: ["  Hello, World!  "])
        #expect(output == "Hello, World!")
    }

    @Test
    func `Supports bash features like pipes`() async throws {
        let sut = makeSUT().sut
        let output = try await sut.bash("echo 'one two three' | wc -w | tr -d ' '")
        #expect(output == "3")
    }
}

// MARK: - Error Handling
extension AsyncNnShellTests {
    @Test
    func `Throws ShellError with the exit code and output for a failing command`() async throws {
        let sut = makeSUT().sut

        do {
            try await sut.bash("echo failure-output; exit 3")
            Issue.record("expected ShellError.failed")
        } catch let ShellError.failed(program, code, output) {
            #expect(program == "/bin/bash")
            #expect(code == 3)
            #expect(output.contains("failure-output"))
        }
    }

    @Test
    func `Throws error for non-existent program`() async {
        let sut = makeSUT().sut
        await #expect(throws: (any Error).self) {
            try await sut.run("/nonexistent/program", args: [])
        }
    }
}

// MARK: - Line Delivery
extension AsyncNnShellTests {
    @Test
    func `Delivers each line while the command is still running`() async throws {
        let sut = makeSUT().sut
        let recorder = LineRecorder()

        try await sut.bash("echo first; sleep 1; echo second") { recorder.record($0) }

        #expect(recorder.lines == ["first", "second"])
        let firstArrival = try #require(recorder.arrivalDates.first)
        let lastArrival = try #require(recorder.arrivalDates.last)
        #expect(lastArrival.timeIntervalSince(firstArrival) > 0.3)
    }

    @Test
    func `Delivers the lines of a program run without a shell`() async throws {
        let sut = makeSUT().sut
        let recorder = LineRecorder()
        let lines = ["first", "$HOME | second"]

        try await sut.run("/bin/echo", args: [lines.joined(separator: "\n")]) { recorder.record($0) }

        #expect(recorder.lines == lines)
    }

    @Test
    func `Delivers an unfinished last line before returning`() async throws {
        let sut = makeSUT().sut
        let recorder = LineRecorder()

        try await sut.bash("printf 'first\\nunfinished'") { recorder.record($0) }

        #expect(recorder.lines == ["first", "unfinished"])
    }

    @Test
    func `Delivers no lines for a command with no output`() async throws {
        let sut = makeSUT().sut
        let recorder = LineRecorder()

        try await sut.bash("true") { recorder.record($0) }

        #expect(recorder.lines.isEmpty)
    }

    @Test
    func `Returns the same trimmed output when lines are delivered`() async throws {
        let sut = makeSUT().sut
        let recorder = LineRecorder()
        let command = "printf '\\n  first\\n\\nsecond  \\n\\n'"
        let outputWithoutDelivery = try await sut.bash(command)

        let output = try await sut.bash(command) { recorder.record($0) }

        #expect(output == outputWithoutDelivery)
    }

    @Test
    func `A failing command delivers its lines and then throws its exit code and output`() async {
        let sut = makeSUT().sut
        let recorder = LineRecorder()

        do {
            try await sut.bash("echo first; echo second; exit 3") { recorder.record($0) }
            Issue.record("Expected command to throw")
        } catch let ShellError.failed(_, code, output) {
            #expect(code == 3)
            #expect(output == "first\nsecond\n")
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
        #expect(recorder.lines == ["first", "second"])
    }

    @Test
    func `Commands running in parallel each deliver their own lines in order`() async throws {
        let sut = makeSUT().sut
        let recorders = ["a", "b", "c", "d"].map { (name: $0, recorder: LineRecorder()) }

        try await withThrowingTaskGroup(of: Void.self) { group in
            for (name, recorder) in recorders {
                group.addTask {
                    try await sut.bash("for i in 1 2 3; do echo \(name)$i; sleep 0.1; done") { recorder.record($0) }
                }
            }
            try await group.waitForAll()
        }

        for (name, recorder) in recorders {
            #expect(recorder.lines == ["\(name)1", "\(name)2", "\(name)3"])
        }
    }

    @Test
    func `Delivers lines live when used through the AsyncShell protocol`() async throws {
        let sut: any AsyncShell = makeSUT().sut
        let recorder = LineRecorder()

        try await sut.bash("echo first; sleep 1; echo second") { recorder.record($0) }

        #expect(recorder.lines == ["first", "second"])
        let firstArrival = try #require(recorder.arrivalDates.first)
        let lastArrival = try #require(recorder.arrivalDates.last)
        #expect(lastArrival.timeIntervalSince(firstArrival) > 0.3)
    }
}

// MARK: - Cancellation
extension AsyncNnShellTests {
    @Test
    func `Cancelling a running command throws CancellationError without waiting for it`() async throws {
        let sut = makeSUT().sut
        let start = Date()
        let task = Task { try await sut.run("/bin/sleep", args: ["30"]) }

        try await Task.sleep(nanoseconds: 200_000_000)
        task.cancel()

        await #expect(throws: CancellationError.self) {
            try await task.value
        }
        #expect(Date().timeIntervalSince(start) < 5)
    }

    @Test
    func `Cancelled process is no longer alive`() async throws {
        let sut = makeSUT().sut
        let pidFile = ProcessProbe.makeTemporaryFilePath()
        let task = Task { try await sut.bash("echo $$ > \(pidFile); exec sleep 30") }

        let processID = try await ProcessProbe.waitForProcessID(in: pidFile)
        task.cancel()
        _ = try? await task.value

        #expect(await ProcessProbe.waitUntilDead(processID))
    }

    @Test
    func `A grandchild that ignores SIGTERM does not survive cancellation`() async throws {
        let sut = makeSUT().sut
        let pidFile = ProcessProbe.makeTemporaryFilePath()
        let task = Task { try await sut.bash("(trap '' TERM; exec sleep 30) & echo $! > \(pidFile); wait") }

        let grandchildID = try await ProcessProbe.waitForProcessID(in: pidFile)
        task.cancel()
        _ = try? await task.value

        #expect(await ProcessProbe.waitUntilDead(grandchildID))
    }

    @Test
    func `Cancelling before the command starts never spawns it`() async throws {
        let sut = makeSUT().sut
        let markerFile = ProcessProbe.makeTemporaryFilePath()
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await sut.bash("touch \(markerFile)")
        }

        await #expect(throws: CancellationError.self) {
            try await task.value
        }
        try await Task.sleep(nanoseconds: 300_000_000)
        #expect(!FileManager.default.fileExists(atPath: markerFile))
    }

    @Test
    func `Cancellation returns even when an escaped process keeps the output pipe open`() async throws {
        let sut = makeSUT().sut
        let pidFile = ProcessProbe.makeTemporaryFilePath()
        let task = Task { try await sut.bash("perl -e 'use POSIX; setsid(); open(F, \">\(pidFile)\"); print F $$; close(F); sleep 8' & wait") }

        let escapedID = try await ProcessProbe.waitForProcessID(in: pidFile)
        let start = Date()
        task.cancel()

        await #expect(throws: CancellationError.self) {
            try await task.value
        }
        #expect(Date().timeIntervalSince(start) < 5)
        kill(escapedID, SIGKILL)
    }

    @Test
    func `Cancelling delivers the unfinished line when an escaped process keeps the output pipe open`() async throws {
        let sut = makeSUT().sut
        let recorder = LineRecorder()
        let pidFile = ProcessProbe.makeTemporaryFilePath()
        let lines = ["first", "unfinished"]
        let script = "print \"\(lines.joined(separator: "\\n"))\"; sleep 8"
        let command = ProcessProbe.makeEscapedCommand(pidFile: pidFile, script: script)
        let task = Task { try await sut.bash(command) { recorder.record($0) } }

        let didStart = await recorder.waitForLine(lines[0])
        task.cancel()
        await #expect(throws: CancellationError.self) {
            try await task.value
        }
        let linesAtThrow = recorder.lines
        kill(try await ProcessProbe.waitForProcessID(in: pidFile), SIGKILL)

        #expect(didStart)
        #expect(linesAtThrow == lines)
    }

    @Test
    func `No line is delivered after a cancelled command throws even when an escaped process keeps writing`() async throws {
        let sut = makeSUT().sut
        let recorder = LineRecorder()
        let pidFile = ProcessProbe.makeTemporaryFilePath()
        let script = "for (1..40) { print \"line $_\\n\"; select(undef, undef, undef, 0.1) }"
        let command = ProcessProbe.makeEscapedCommand(pidFile: pidFile, script: script)
        let task = Task { try await sut.bash(command) { recorder.record($0) } }

        let didStart = await recorder.waitForLine("line 1")
        task.cancel()
        await #expect(throws: CancellationError.self) {
            try await task.value
        }
        let linesAtThrow = recorder.lines
        let escapedID = try await ProcessProbe.waitForProcessID(in: pidFile)

        #expect(await ProcessProbe.waitUntilDead(escapedID))
        #expect(didStart)
        #expect(recorder.lines == linesAtThrow)
    }
}

// MARK: - Terminating Child Processes
extension AsyncNnShellTests {
    @Test
    func `Shutting down child processes stops a running command and its grandchild`() async throws {
        let (sut, registry) = makeSUT()
        let pidFile = ProcessProbe.makeTemporaryFilePath()
        let task = Task { try await sut.bash("sleep 30 & echo $! > \(pidFile); wait") }
        let grandchildID = try await ProcessProbe.waitForProcessID(in: pidFile)

        registry.terminateAll(gracePeriod: 1)

        await #expect(throws: (any Error).self) {
            try await task.value
        }
        #expect(await ProcessProbe.waitUntilDead(grandchildID))
    }

    @Test
    func `A finished command is no longer tracked`() async throws {
        let (sut, registry) = makeSUT()

        try await sut.run("/bin/echo", args: ["done"])

        #expect(registry.isEmpty)
    }

    @Test
    func `A cancelled command is no longer tracked`() async throws {
        let (sut, registry) = makeSUT()
        let pidFile = ProcessProbe.makeTemporaryFilePath()
        let task = Task { try await sut.bash("echo $$ > \(pidFile); exec sleep 30") }
        _ = try await ProcessProbe.waitForProcessID(in: pidFile)

        task.cancel()
        _ = try? await task.value

        #expect(registry.isEmpty)
    }

    @Test
    func `A command started after shutdown throws CancellationError without launching`() async {
        let (sut, registry) = makeSUT()
        let markerFile = ProcessProbe.makeTemporaryFilePath()
        registry.terminateAll(gracePeriod: 1)

        await #expect(throws: CancellationError.self) {
            try await sut.bash("touch \(markerFile)")
        }
        #expect(!FileManager.default.fileExists(atPath: markerFile))
    }
}

// MARK: - Standard Input
extension AsyncNnShellTests {
    @Test
    func `Runs a program with stdin connected to the null device`() async throws {
        let sut = makeSUT().sut
        let output = try await cancellingAfterDeadline { try await sut.run("/bin/sh", args: ["-c", nullStdinCheck]) }
        #expect(output == "null")
    }

    @Test
    func `A program reading stdin sees end of input immediately`() async throws {
        let sut = makeSUT().sut
        let output = try await cancellingAfterDeadline { try await sut.run("/bin/sh", args: ["-c", "cat; echo done"]) }
        #expect(output == "done")
    }
}

// MARK: - SUT
private extension AsyncNnShellTests {
    func makeSUT() -> (sut: AsyncNnShell, registry: ProcessGroupRegistry) {
        let registry = ProcessGroupRegistry()
        return (.init(registry: registry), registry)
    }
}

// MARK: - Helpers
private extension AsyncNnShellTests {
    var nullStdinCheck: String {
        "[ /dev/stdin -ef /dev/null ] && echo null || echo inherited"
    }

    /// Cancels the command if it outlives the deadline, so a command stopped by job control fails instead of hanging.
    func cancellingAfterDeadline(_ operation: @escaping @Sendable () async throws -> String) async throws -> String {
        let task = Task { try await operation() }
        let watchdog = Task {
            try await Task.sleep(for: .seconds(5))
            task.cancel()
        }
        defer { watchdog.cancel() }
        return try await task.value
    }
}
