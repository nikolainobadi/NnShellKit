//
//  MockAsyncShellTests.swift
//  NnShellKitTests
//
//  Created by Nikolai Nobadi on 9/21/26.
//

import Testing
import NnShellTesting

struct MockAsyncShellTests {
    @Test
    func `A new mock has no recorded commands`() {
        let sut = makeSUT(results: .ordered([]))
        #expect(sut.executedCommands.isEmpty)
        #expect(sut.wasUnused)
    }

    @Test
    func `Records commands and returns configured results in order`() async throws {
        let sut = makeSUT(results: .ordered(["first", "second"]))

        let output1 = try await sut.bash("git status")
        let output2 = try await sut.run("/usr/bin/git", args: ["log"])

        #expect(output1 == "first")
        #expect(output2 == "second")
        #expect(sut.executedCommands == ["git status", "/usr/bin/git log"])
    }

    @Test
    func `Returns results mapped to specific commands`() async throws {
        let sut = makeSUT(results: .byCommand([MockCommand(command: "git status", output: "clean")]))

        let output = try await sut.bash("git status")

        #expect(output == "clean")
    }
}

// MARK: - Cancellation
extension MockAsyncShellTests {
    @Test
    func `Throws CancellationError without recording when the task is cancelled`() async {
        let sut = makeSUT(results: .ordered(["unused"]))
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await sut.bash("git push")
        }

        await #expect(throws: CancellationError.self) {
            try await task.value
        }
        #expect(sut.wasUnused)
    }
}

// MARK: - Line Delivery
extension MockAsyncShellTests {
    @Test
    func `Delivers a command's result line by line and returns it`() async throws {
        let lines = ["first", "", "  second"]
        let result = lines.joined(separator: "\n")
        let sut = makeSUT(results: .ordered([result]))
        let recorder = LineRecorder()

        let output = try await sut.bash("git log") { recorder.record($0) }

        #expect(output == result)
        #expect(recorder.lines == lines)
    }

    @Test
    func `Delivers a program's result line by line and records it once`() async throws {
        let lines = ["first", "second"]
        let sut = makeSUT(results: .ordered([lines.joined(separator: "\n")]))
        let recorder = LineRecorder()

        try await sut.run("/usr/bin/git", args: ["log"]) { recorder.record($0) }

        #expect(recorder.lines == lines)
        #expect(sut.executedCommands == ["/usr/bin/git log"])
    }

    @Test
    func `Delivers no lines for an empty result`() async throws {
        let sut = makeSUT(results: .ordered([""]))
        let recorder = LineRecorder()

        try await sut.bash("git status") { recorder.record($0) }

        #expect(recorder.lines.isEmpty)
    }

    @Test
    func `Throws CancellationError without delivering lines when the task is cancelled`() async {
        let sut = makeSUT(results: .ordered(["unused"]))
        let recorder = LineRecorder()
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await sut.bash("git push") { recorder.record($0) }
        }

        await #expect(throws: CancellationError.self) {
            try await task.value
        }
        #expect(recorder.lines.isEmpty)
    }

    @Test
    func `A mapped error delivers its output line by line before it is thrown`() async {
        let command = "swift build"
        let lines = ["compiling", "error: failed"]
        let errorOutput = lines.joined(separator: "\n")
        let error = ShellError.failed(program: "/bin/bash", code: 3, output: errorOutput)
        let sut = makeSUT(results: .byCommand([MockCommand(command: command, error: error)]))
        let recorder = LineRecorder()

        do {
            try await sut.bash(command) { recorder.record($0) }
            Issue.record("Expected command to throw")
        } catch let ShellError.failed(_, code, output) {
            #expect(code == 3)
            #expect(output == errorOutput)
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
        #expect(recorder.lines == lines)
    }
}

// MARK: - SUT
private extension MockAsyncShellTests {
    enum Results {
        case ordered([String])
        case byCommand([MockCommand])
    }

    func makeSUT(results: Results) -> MockAsyncShell {
        switch results {
        case .ordered(let results):
            return .init(results: results, shouldThrowErrorOnFinal: false)
        case .byCommand(let commands):
            return .init(commands: commands)
        }
    }
}
