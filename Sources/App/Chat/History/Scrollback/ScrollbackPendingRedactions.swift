// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

/** The message identifiers one view was asked to redact before their lines
 were stored, oldest first.

 Kept in the order they arrived so the ceiling evicts the one that has waited
 longest, the least likely still to be in flight, rather than whichever a hash
 happens to put first. There is no expiry by age: a line can legitimately
 arrive much later, in a history page fetched after the redaction. */
struct ScrollbackPendingRedactions {
	let limit: Int
	private var order: [MessageIdentifierKey] = []
	private var members: Set<MessageIdentifierKey> = []

	init(limit: Int) {
		self.limit = max(1, limit)
	}

	var isEmpty: Bool {
		members.isEmpty
	}

	var count: Int {
		members.count
	}

	func contains(_ identifier: MessageIdentifierKey) -> Bool {
		members.contains(identifier)
	}

	/// Adds `identifier` as the newest, unless it is already waiting, and
	/// drops the oldest past the limit.
	mutating func insert(_ identifier: MessageIdentifierKey) {
		guard members.insert(identifier).inserted else { return }
		order.append(identifier)
		while order.count > limit {
			members.remove(order.removeFirst())
		}
	}

	mutating func remove(_ identifier: MessageIdentifierKey) {
		guard members.remove(identifier) != nil, let index = order.firstIndex(of: identifier) else { return }
		order.remove(at: index)
	}
}
