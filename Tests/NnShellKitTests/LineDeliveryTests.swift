//
//  LineDeliveryTests.swift
//  NnShellKitTests
//
//  Created by Nikolai Nobadi on 12/27/26.
//

import Testing
import Foundation
@testable import NnShellKit

struct LineDeliveryTests {
    @Test
    func `Delivers each complete line in order`() {
        let (sut, recorder) = makeSUT()
        let lines = ["first", "second", "third"]

        sut.receive(makeChunk(lines: lines))

        #expect(recorder.lines == lines)
    }

    @Test
    func `Keeps blank lines and surrounding spaces`() {
        let (sut, recorder) = makeSUT()
        let lines = ["", "  padded  ", "", "\tindented"]

        sut.receive(makeChunk(lines: lines))

        #expect(recorder.lines == lines)
    }

    @Test
    func `Holds an unfinished line until the rest of it arrives`() {
        let (sut, recorder) = makeSUT()
        let start = "unfin"
        let rest = "ished"

        sut.receive(makeChunk(start))
        #expect(recorder.lines.isEmpty)

        sut.receive(makeChunk(lines: [rest]))
        #expect(recorder.lines == [start + rest])
    }

    @Test
    func `Decodes a character split across two chunks`() {
        let (sut, recorder) = makeSUT()
        let line = "🚀 launched"
        let chunk = makeChunk(lines: [line])

        sut.receive(chunk.prefix(2))
        sut.receive(chunk.dropFirst(2))

        #expect(recorder.lines == [line])
    }
}

// MARK: - Windows Line Endings
extension LineDeliveryTests {
    @Test
    func `Removes a carriage return before the newline`() {
        let (sut, recorder) = makeSUT()
        let lines = ["first", "", "second"]

        sut.receive(makeChunk(lines: lines, ending: "\r\n"))

        #expect(recorder.lines == lines)
    }

    @Test
    func `Removes a line ending split across two chunks`() {
        let (sut, recorder) = makeSUT()
        let line = "first"
        let chunk = makeChunk(lines: [line], ending: "\r\n")

        sut.receive(chunk.dropLast())
        sut.receive(chunk.suffix(1))

        #expect(recorder.lines == [line])
    }
}

// MARK: - Finishing
extension LineDeliveryTests {
    @Test
    func `Finishing delivers an unfinished last line`() {
        let (sut, recorder) = makeSUT()
        let completeLine = "first"
        let unfinishedLine = "unfinished"
        sut.receive(makeChunk(lines: [completeLine]))
        sut.receive(makeChunk(unfinishedLine))

        sut.finish()

        #expect(recorder.lines == [completeLine, unfinishedLine])
    }

    @Test
    func `Finishing after a complete line delivers nothing more`() {
        let (sut, recorder) = makeSUT()
        let line = "first"
        sut.receive(makeChunk(lines: [line]))

        sut.finish()

        #expect(recorder.lines == [line])
    }

    @Test
    func `Finishing twice delivers the last line only once`() {
        let (sut, recorder) = makeSUT()
        let line = "unfinished"
        sut.receive(makeChunk(line))

        sut.finish()
        sut.finish()

        #expect(recorder.lines == [line])
    }
}

// MARK: - After Finishing
extension LineDeliveryTests {
    @Test
    func `Delivers nothing that arrives after finishing`() {
        let (sut, recorder) = makeSUT()
        sut.finish()

        sut.receive(makeChunk(lines: ["late"]))

        #expect(recorder.lines.isEmpty)
    }

    @Test
    func `Finishing waits for a callback that is still running`() {
        let (sut, recorder) = makeSUT()
        let line = "first"
        let chunk = makeChunk(lines: [line])
        recorder.blockNextCallback()
        let receiving = BackgroundRun { sut.receive(chunk) }
        #expect(recorder.waitForLine(line))

        let finishing = BackgroundRun { sut.finish() }
        let outcomeWhileBlocked = finishing.outcome(waitingUpTo: 0.5)
        recorder.releaseCallback()

        #expect(outcomeWhileBlocked.isStillRunning)
        #expect(finishing.outcome(waitingUpTo: 5).didReturn)
        #expect(receiving.outcome(waitingUpTo: 5).didReturn)
    }
}

// MARK: - Helpers
private extension LineDeliveryTests {
    func makeChunk(_ text: String) -> Data {
        return .init(text.utf8)
    }

    func makeChunk(lines: [String], ending: String = "\n") -> Data {
        return makeChunk(lines.map { $0 + ending }.joined())
    }
}

// MARK: - SUT
private extension LineDeliveryTests {
    func makeSUT() -> (sut: LineDelivery, recorder: LineRecorder) {
        let recorder = LineRecorder()
        let sut = LineDelivery(onLine: { recorder.record($0) })

        return (sut, recorder)
    }
}
