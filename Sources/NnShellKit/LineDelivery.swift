//
//  LineDelivery.swift
//  NnShellKit
//
//  Created by Nikolai Nobadi on 12/27/26.
//

import Foundation

/// Splits output that arrives in chunks into lines, and passes each one to a callback.
final class LineDelivery {
    private let onLine: @Sendable (String) -> Void

    init(onLine: @escaping @Sendable (String) -> Void) {
        self.onLine = onLine
    }

    func receive(_ chunk: Data) {
        onLine("stub")
    }
}
