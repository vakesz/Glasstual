// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// The host's two wire-order classes. Bypass writes overtake queued ordinary
/// writes, but retain their own order.
public nonisolated struct ConnectionHostSendQueue: Sendable {
	private var bypass = FIFO()
	private var ordinary = FIFO()

	public init() {}

	public var isEmpty: Bool {
		bypass.isEmpty && ordinary.isEmpty
	}

	/// Whether the write ``takeFirst()`` returns next is exempt from pacing.
	public var firstBypassesFloodControl: Bool {
		bypass.isEmpty == false
	}

	public mutating func append(_ data: Data, bypassingFloodControl: Bool) {
		if bypassingFloodControl {
			bypass.append(data)
		} else {
			ordinary.append(data)
		}
	}

	public mutating func takeFirst() -> Data? {
		bypass.takeFirst() ?? ordinary.takeFirst()
	}

	public mutating func removeAll() {
		bypass.removeAll()
		ordinary.removeAll()
	}

	/// Popping advances a head instead of shifting every queued line. Compact
	/// only after at least half the storage has been consumed, so the total
	/// copying over any run of dequeues stays proportional to its writes.
	private struct FIFO {
		private var elements: [Data] = []
		private var head = 0

		var isEmpty: Bool {
			head == elements.count
		}

		mutating func append(_ data: Data) {
			elements.append(data)
		}

		mutating func takeFirst() -> Data? {
			guard head < elements.count else { return nil }
			let data = elements[head]
			head += 1
			if head == elements.count {
				removeAll()
			} else if head >= 64, head * 2 >= elements.count {
				elements.removeFirst(head)
				head = 0
			}
			return data
		}

		mutating func removeAll() {
			// Reuse small queues; release storage from a completed burst.
			elements.removeAll(keepingCapacity: elements.capacity <= 512)
			head = 0
		}
	}
}
