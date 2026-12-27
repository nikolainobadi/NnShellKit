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
final class LineDelivery {
    private let onLine: @Sendable (String) -> Void
    private var unfinishedLine = Data()

    init(onLine: @escaping @Sendable (String) -> Void) {
        self.onLine = onLine
    }

    /// Delivers every line that `chunk` completes, and holds what's left until the rest arrives.
    func receive(_ chunk: Data) {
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

    /// Delivers the last line when the output ended without a newline.
    func finish() {
        guard !unfinishedLine.isEmpty else {
            return
        }

        let line = unfinishedLine
        unfinishedLine = Data()
        deliver(line)
    }
}

// MARK: - Private Methods
private extension LineDelivery {
    /// Removes the `\r` of a `\r\n` line ending, whose `\n` is already gone.
    func removingCarriageReturn(from line: Data) -> Data {
        return line.last == UInt8(ascii: "\r") ? line.dropLast() : line
    }

    func deliver(_ line: Data) {
        onLine(String(decoding: line, as: UTF8.self))
    }
}
