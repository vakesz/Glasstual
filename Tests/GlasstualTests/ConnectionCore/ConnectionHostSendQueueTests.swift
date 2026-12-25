// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import ConnectionCore
import Foundation
import Testing

@Suite("Connection host send queue")
nonisolated struct ConnectionHostSendQueueTests {
	private static func line(_ text: String) -> Data {
		Data(text.utf8)
	}

	private static func drain(_ queue: inout ConnectionHostSendQueue) -> [Data] {
		var taken: [Data] = []
		while let line = queue.takeFirst() {
			taken.append(line)
		}
		return taken
	}

	@Test("A bypassing write overtakes the ordinary ones, and each class keeps its order")
	func bypassOvertakes() {
		var queue = ConnectionHostSendQueue()
		queue.append(Self.line("one"), bypassingFloodControl: false)
		queue.append(Self.line("PONG 1"), bypassingFloodControl: true)
		queue.append(Self.line("two"), bypassingFloodControl: false)
		queue.append(Self.line("PONG 2"), bypassingFloodControl: true)

		#expect(queue.firstBypassesFloodControl)
		#expect(queue.takeFirst() == Self.line("PONG 1"))
		#expect(queue.takeFirst() == Self.line("PONG 2"))
		#expect(queue.firstBypassesFloodControl == false)
		#expect(Self.drain(&queue) == [Self.line("one"), Self.line("two")])
		#expect(queue.isEmpty)
	}

	@Test("Clearing empties both classes, and the queue still works")
	func clearingEmptiesBoth() {
		var queue = ConnectionHostSendQueue()
		queue.append(Self.line("ordinary"), bypassingFloodControl: false)
		queue.append(Self.line("bypass"), bypassingFloodControl: true)

		queue.removeAll()

		#expect(queue.isEmpty)
		#expect(queue.takeFirst() == nil)
		queue.append(Self.line("next"), bypassingFloodControl: false)
		#expect(Self.drain(&queue) == [Self.line("next")])
	}

	/// The queue drops what it has handed out in bulk, which must not lose or
	/// repeat a line that is appended in between.
	@Test("A long run keeps every line in order while lines are still being added")
	func longRunsKeepOrder() {
		var queue = ConnectionHostSendQueue()
		var taken: [Data] = []
		let lines = (0 ..< 2000).map { Self.line("line \($0)") }

		for (index, line) in lines.enumerated() {
			queue.append(line, bypassingFloodControl: false)
			if index.isMultiple(of: 3) == false, let first = queue.takeFirst() {
				taken.append(first)
			}
		}
		taken += Self.drain(&queue)

		#expect(taken == lines)
	}
}
