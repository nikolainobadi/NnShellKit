//
//  LineDelivery.swift
//  NnShellKit
//
//  Created by Nikolai Nobadi on 12/27/26.
//

import Foundation

/// Splits output that arrives in chunks into lines, and passes each one to a callback.
///
/// It splits bytes and decodes only whole lines, because a chunk can end inside a character.
///
/// The lock is held while the callback runs. That keeps lines in order, and makes `finish()` wait
/// for a running callback, so none runs after it returns. The callback must not call back into
/// the same delivery, which would deadlock.
final class LineDelivery: @unchecked Sendable {
    private let lock = NSLock()
    private let onLine: @Sendable (String) -> Void
    private var unfinishedLine = Data()
    private var isFinished = false

    init(onLine: @escaping @Sendable (String) -> Void) {
        self.onLine = onLine
    }

    /// Delivers every line that `chunk` completes, and holds what's left until the rest arrives.
    ///
    /// Does nothing once `finish()` has been called.
    func receive(_ chunk: Data) {
        lock.withLock {
            guard !isFinished else {
                return
            }

            deliverCompletedLines(in: chunk)
        }
    }

    /// Delivers the last line when the output ended without a newline, then stops delivery for good.
    func finish() {
        lock.withLock {
            guard !isFinished else {
                return
            }

            isFinished = true

            if !unfinishedLine.isEmpty {
                deliver(unfinishedLine)
            }
        }
    }
}

// MARK: - Finished Output
extension LineDelivery {
    /// Delivers every line of output that is already complete.
    static func replay(_ output: String, onLine: @escaping @Sendable (String) -> Void) {
        let delivery = LineDelivery(onLine: onLine)
        delivery.receive(Data(output.utf8))
        delivery.finish()
    }

    /// Delivers every line of the output a failed command left in its error.
    static func replay(_ error: ShellError, onLine: @escaping @Sendable (String) -> Void) {
        switch error {
        case .failed(_, _, let output):
            replay(output, onLine: onLine)
        }
    }
}

// MARK: - Private Methods
private extension LineDelivery {
    /// Call only while holding the lock.
    func deliverCompletedLines(in chunk: Data) {
        let pieces = chunk.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false)

        for piece in pieces.dropLast() {
            let line = unfinishedLine + piece
            unfinishedLine = Data()
            deliver(removingCarriageReturn(from: line))
        }

        if let remainder = pieces.last {
            unfinishedLine.append(remainder)
        }
    }

    /// Removes the `\r` of a `\r\n` line ending, whose `\n` is already gone.
    func removingCarriageReturn(from line: Data) -> Data {
        return line.last == UInt8(ascii: "\r") ? line.dropLast() : line
    }

    func deliver(_ line: Data) {
        onLine(String(decoding: line, as: UTF8.self))
    }
}
